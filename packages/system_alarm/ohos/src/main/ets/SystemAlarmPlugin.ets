import {
  AbilityAware,
  AbilityPluginBinding,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import EventChannel, {
  EventSink,
  StreamHandler
} from '@ohos/flutter_ohos/src/main/ets/plugin/common/EventChannel';
import {
  AbilityLifecycleCallback,
  bundleManager,
  common,
  UIAbility
} from '@kit.AbilityKit';
import { commonEventManager, deviceInfo } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { notificationManager } from '@kit.NotificationKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';

const METHODS_CHANNEL = 'system_alarm/methods';
const EVENTS_CHANNEL = 'system_alarm/events';
const ENVIRONMENT_CHANNEL = 'system_alarm/environment';
const STORE_NAME = 'system_alarm_native';
const STORE_KEY = 'state';
const MAX_JOURNAL_EVENTS = 256;
const REMINDER_GROUP_ID = 'com.wheretosleepinnju.system_alarm';

interface NativeAlarmRecord {
  id: string;
  reminderId: number;
  platformId: string;
  fireAtEpochMillis: number;
  notificationId: number;
  title: string;
  body: string | null;
  soundAsset: string | null;
  payload: ESObject;
}

interface NativeEventRecord {
  id: string;
  kind: string;
  reliability: string;
  atEpochMillis: number;
  payload: ESObject;
  message: string | null;
}

interface PersistedState {
  records: Array<NativeAlarmRecord>;
  journal: Array<NativeEventRecord>;
  nextNotificationId: number;
  lastNotificationEnabled: boolean | null;
  ringDurationSeconds: number;
  customRingUri: string | null;
}

/**
 * Shape of one entry delivered by reminderAgentManager.subscribeReminderState.
 * The API is only declared from API 23, so it is modelled locally; the pinned
 * Flutter engine already requires an API 26 SDK.
 */
interface ReminderStateEvent {
  reminderId: number;
  buttonType: number;
  isMessageResent: boolean;
}

class PermissionStatusLifecycleCallback extends AbilityLifecycleCallback {
  private onForeground: () => void;

  constructor(onForeground: () => void) {
    super();
    this.onForeground = onForeground;
  }

  onAbilityForeground(_ability: UIAbility): void {
    this.onForeground();
  }

  onAbilityBackground(_ability: UIAbility): void {
    this.onForeground();
  }
}

/**
 * HarmonyOS implementation of the system_alarm Flutter plugin.
 *
 * A rebuild record is kept independently from the Dart AlarmStore. The system
 * reminder ID is the platform identity; it must never be replaced with a
 * logical ID or a notification ID.
 */
export default class SystemAlarmPlugin implements FlutterPlugin, MethodCallHandler, AbilityAware {
  private methods: MethodChannel | null = null;
  private events: EventChannel | null = null;
  private environment: EventChannel | null = null;
  private eventSink: EventSink | null = null;
  private environmentSink: EventSink | null = null;
  private replayingEvents: boolean = false;
  private pendingLiveEvents: Array<NativeEventRecord> = [];
  private pendingEnvironmentEvents: Array<string> = [];

  private applicationContext: ESObject | null = null;
  private abilityContext: common.UIAbilityContext | null = null;
  private lifecycleCallbackId: number | null = null;
  private lifecycleCallback: PermissionStatusLifecycleCallback | null = null;
  private commonEventSubscriber: commonEventManager.CommonEventSubscriber | null = null;
  private bundleName: string = '';
  private abilityName: string = '';
  private prefs: preferences.Preferences | null = null;
  private state: PersistedState = {
    records: [],
    journal: [],
    nextNotificationId: 1,
    lastNotificationEnabled: null,
    ringDurationSeconds: 0,
    customRingUri: null
  };
  private stateLoaded: boolean = false;
  private loadingState: Promise<void> | null = null;
  private operationQueue: Promise<void> = Promise.resolve();
  private reminderStateSubscribed: boolean = false;

  getUniqueClassName(): string {
    return 'SystemAlarmPlugin';
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    const ability = binding.getAbility();
    this.abilityContext = ability.context as common.UIAbilityContext;
    try {
      this.abilityName = this.abilityContext.abilityInfo.name;
    } catch (_error) {
      try {
        this.abilityName = (ability as ESObject).abilityInfo.name as string;
      } catch (_nestedError) {
        this.abilityName = '';
      }
    }
    this.initializePermissionSnapshot();
    this.subscribeToReminderStateIfAvailable();
  }

  onDetachedFromAbility(): void {
    this.abilityContext = null;
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.applicationContext = binding.getApplicationContext() as ESObject;
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
      );
      this.bundleName = info.name;
    } catch (_error) {
      this.bundleName = '';
    }

    this.methods = new MethodChannel(binding.getBinaryMessenger(), METHODS_CHANNEL);
    this.methods.setMethodCallHandler(this);

    this.events = new EventChannel(binding.getBinaryMessenger(), EVENTS_CHANNEL);
    this.events.setStreamHandler(this.createEventsHandler());

    this.environment = new EventChannel(binding.getBinaryMessenger(), ENVIRONMENT_CHANNEL);
    this.environment.setStreamHandler(this.createEnvironmentHandler());

    this.registerAbilityLifecycleCallback();
    this.subscribeToEnvironmentEvents();
    if (this.abilityContext !== null) {
      this.initializePermissionSnapshot();
      this.subscribeToReminderStateIfAvailable();
    }
    this.ensureStateLoaded().catch(() => {
      // Method calls surface storage failures through their regular error path.
    });
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.methods?.setMethodCallHandler(null);
    this.events?.setStreamHandler(null);
    this.environment?.setStreamHandler(null);
    this.methods = null;
    this.events = null;
    this.environment = null;
    this.eventSink = null;
    this.environmentSink = null;
    this.removeAbilityLifecycleCallback();
    this.unsubscribeFromEnvironmentEvents();
    this.applicationContext = null;
    this.prefs = null;
    this.stateLoaded = false;
    this.loadingState = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.serializeOperation(async () => {
      await this.ensureStateLoaded();
      await this.dispatchMethod(call, result);
    }).catch((error: ESObject) => {
      result.error('system_alarm_error', this.errorMessage(error), null);
    });
  }

  private async dispatchMethod(call: MethodCall, result: MethodResult): Promise<void> {
    switch (call.method) {
      case 'configure':
        await this.configure(call.argument('ohos') as ESObject);
        result.success(null);
        return;
      case 'capabilities':
        result.success(this.capabilitiesMap());
        return;
      case 'authorizations':
        result.success(await this.authorizationsList());
        return;
      case 'requestAuthorization':
        result.success(await this.requestAuthorization(call.argument('kind') as string));
        return;
      case 'openSettings':
        await this.openSettings(call.argument('kind') as string);
        result.success(null);
        return;
      case 'schedule':
        result.success(await this.schedule(
          call.argument('request') as ESObject,
          call.argument('platformId') as string | null
        ));
        return;
      case 'cancel':
        result.success(await this.cancel(
          call.argument('id') as string,
          call.argument('platformId') as string | null
        ));
        return;
      case 'scheduled':
        result.success(await this.scheduled());
        return;
      default:
        result.notImplemented();
    }
  }

  private serializeOperation<T>(operation: () => Promise<T>): Promise<T> {
    const next = this.operationQueue.then(operation, operation);
    this.operationQueue = next.then(() => undefined, () => undefined);
    return next;
  }

  private async ensureStateLoaded(): Promise<void> {
    if (this.stateLoaded) {
      return;
    }
    if (this.loadingState !== null) {
      return this.loadingState;
    }
    this.loadingState = this.loadState();
    try {
      await this.loadingState;
    } finally {
      this.loadingState = null;
    }
  }

  private async loadState(): Promise<void> {
    if (this.applicationContext === null) {
      throw new Error('Application context is not attached');
    }
    this.prefs = await preferences.getPreferences(
      this.applicationContext as Context,
      { name: STORE_NAME }
    );
    const raw = this.prefs.getSync(STORE_KEY, '') as string;
    if (raw.length > 0) {
      try {
        const saved = JSON.parse(raw) as PersistedState;
        this.state.records = Array.isArray(saved.records) ? saved.records : [];
        this.state.journal = Array.isArray(saved.journal) ? saved.journal : [];
        this.state.nextNotificationId =
          typeof saved.nextNotificationId === 'number' && saved.nextNotificationId > 0
            ? saved.nextNotificationId
            : 1;
        this.state.lastNotificationEnabled =
          typeof saved.lastNotificationEnabled === 'boolean'
            ? saved.lastNotificationEnabled
            : null;
        this.state.ringDurationSeconds =
          typeof saved.ringDurationSeconds === 'number' &&
            Number.isFinite(saved.ringDurationSeconds)
            ? this.clampRingDuration(saved.ringDurationSeconds)
            : 0;
        this.state.customRingUri =
          typeof saved.customRingUri === 'string' ? saved.customRingUri : null;
      } catch (_error) {
        // Keep system enumeration available for orphan cleanup if the native
        // rebuild record is damaged; do not infer IDs from invalid JSON.
        this.state.records = [];
        this.state.journal = [];
        this.state.nextNotificationId = 1;
      }
    }
    this.stateLoaded = true;
  }

  private async configure(ohosOptions: ESObject): Promise<void> {
    const rawDuration = Number(this.mapValue(ohosOptions, 'ringDurationSeconds') ?? 0);
    if (!Number.isFinite(rawDuration)) {
      throw new Error('ohos.ringDurationSeconds must be a finite number');
    }
    const ringDurationSeconds = this.clampRingDuration(rawDuration);
    const rawCustomRingUri = this.mapValue(ohosOptions, 'customRingUri');
    if (rawCustomRingUri !== null && rawCustomRingUri !== undefined &&
      typeof rawCustomRingUri !== 'string') {
      throw new Error('ohos.customRingUri must be a string or null');
    }
    // Pass this URI through verbatim. `resource://RAWFILE/...` is a community
    // convention, not a first-party-confirmed URI, and still needs device QA.
    const customRingUri = typeof rawCustomRingUri === 'string' ? rawCustomRingUri : null;

    // configure is the only options ingress. Repeating an identical configure
    // is a no-op; changed options are persisted for subsequent schedules.
    if (this.state.ringDurationSeconds === ringDurationSeconds &&
      this.state.customRingUri === customRingUri) {
      return;
    }
    const previousRingDurationSeconds = this.state.ringDurationSeconds;
    const previousCustomRingUri = this.state.customRingUri;
    this.state.ringDurationSeconds = ringDurationSeconds;
    this.state.customRingUri = customRingUri;
    try {
      await this.persistState();
    } catch (error) {
      this.state.ringDurationSeconds = previousRingDurationSeconds;
      this.state.customRingUri = previousCustomRingUri;
      // ArkTS only allows throwing Error values, so re-wrap the caught value.
      throw new Error(this.errorMessage(error));
    }
  }

  private clampRingDuration(value: number): number {
    return Math.max(0, Math.min(1800, Math.trunc(value)));
  }

  private async persistState(): Promise<void> {
    if (this.prefs === null) {
      throw new Error('Native alarm storage is unavailable');
    }
    this.prefs.putSync(STORE_KEY, JSON.stringify(this.state));
    await this.prefs.flush();
  }

  private capabilitiesMap(): ESObject {
    return {
      scheduler: 'system',
      ringer: 'system',
      canSnooze: true,
      canCustomSound: true,
      canFullScreen: false,
      canQuery: true,
      canCancel: true,
      canDetectFired: false,
      maxScheduled: this.maxScheduled(),
      maxSoundLengthMillis: null,
      requiresWidgetExtension: false,
      requiresHostEntitlement: false,
      canDetectSilentSwitch: false,
      canDetectAlarmVolume: false
    } as ESObject;
  }

  private maxScheduled(): number {
    return deviceInfo.sdkApiVersion >= 26 ? 64 : 30;
  }

  private async authorizationsList(): Promise<Array<ESObject>> {
    let notificationStatus: string = 'unknown';
    try {
      notificationStatus = notificationManager.isNotificationEnabledSync() ? 'granted' : 'denied';
    } catch (_error) {
      notificationStatus = 'unknown';
    }
    return [
      {
        kind: 'notifications',
        status: notificationStatus,
        canRequest: true,
        hasSettingsPage: true
      } as ESObject,
      {
        kind: 'agentReminder',
        status: 'unknown',
        canRequest: false,
        hasSettingsPage: false
      } as ESObject
    ];
  }

  private async requestAuthorization(kind: string): Promise<ESObject> {
    if (kind === 'notifications') {
      if (this.abilityContext === null) {
        throw new Error('Notification authorization requires an attached UIAbility');
      }
      await notificationManager.requestEnableNotification(this.abilityContext);
      let status: string = 'unknown';
      try {
        status = notificationManager.isNotificationEnabledSync() ? 'granted' : 'denied';
      } catch (_error) {
        status = 'unknown';
      }
      if (status !== 'unknown') {
        await this.recordNotificationSnapshot(status === 'granted');
      }
      return {
        kind: 'notifications',
        status: status,
        canRequest: true,
        hasSettingsPage: true
      } as ESObject;
    }
    if (kind === 'agentReminder') {
      return {
        kind: 'agentReminder',
        status: 'unknown',
        canRequest: false,
        hasSettingsPage: false
      } as ESObject;
    }
    return {
      kind: kind,
      status: 'unknown',
      canRequest: false,
      hasSettingsPage: false
    } as ESObject;
  }

  private async openSettings(kind: string): Promise<void> {
    if (kind !== 'notifications') {
      // There is no public agent-reminder entitlement settings destination.
      return;
    }
    if (this.abilityContext === null) {
      throw new Error('Notification settings require an attached UIAbility');
    }
    if (deviceInfo.sdkApiVersion < 13) {
      throw new Error('Notification settings page API requires API version 13 or later');
    }
    await notificationManager.openNotificationSettings(this.abilityContext);
  }

  private async schedule(request: ESObject, suppliedPlatformId: string | null): Promise<ESObject> {
    const requestId = this.mapValue(request, 'id');
    const requestTitle = this.mapValue(request, 'title');
    const id = typeof requestId === 'string' ? requestId as string : '';
    const title = typeof requestTitle === 'string' ? requestTitle as string : '';
    const fireAt = Number(this.mapValue(request, 'fireAtEpochMillis'));
    const requestBody = this.mapValue(request, 'body');
    const body = typeof requestBody === 'string' ? requestBody as string : null;
    // OHOS sound behavior is configured through SystemAlarmOptions; the
    // per-request Dart soundAsset is not an alternate configuration route.
    const customRingUri = this.state.customRingUri;
    const snoozeValue = this.mapValue(request, 'snoozeMillis');
    const snoozeMillis = snoozeValue === null || snoozeValue === undefined
      ? null
      : Number(snoozeValue);
    const payload = this.cloneMap(this.mapValue(request, 'payload'));

    if (id.length === 0 || title.length === 0 || !Number.isFinite(fireAt)) {
      return this.scheduleResult(id, 'notScheduled', 'invalidRequest', null, null);
    }
    if (fireAt <= Date.now()) {
      return this.scheduleResult(id, 'notScheduled', 'inThePast', null, null);
    }
    if (snoozeMillis !== null && (!Number.isFinite(snoozeMillis) || snoozeMillis <= 0)) {
      return this.scheduleResult(id, 'notScheduled', 'invalidRequest', null, null);
    }
    if (this.bundleName.length === 0 || this.abilityName.length === 0) {
      return this.scheduleResult(id, 'notScheduled', 'platformError', null, null);
    }

    let valid = await this.cleanupExpiredReminders();
    const oldRecord = this.state.records.find((record) => record.id === id);
    const oldPlatformId = suppliedPlatformId ?? oldRecord?.platformId ?? null;
    if (oldPlatformId !== null) {
      const oldId = this.parsePlatformId(oldPlatformId);
      if (oldId === null) {
        return this.scheduleResult(id, 'notScheduled', 'invalidRequest', null, null);
      }
      try {
        await reminderAgentManager.cancelReminder(oldId);
      } catch (error) {
        if (this.errorCode(error) !== 1700003) {
          return this.scheduleResult(id, 'notScheduled', 'platformError', null, oldPlatformId);
        }
      }
      this.state.records = this.state.records.filter((record) => record.reminderId !== oldId);
      await this.persistState();
      await this.appendEvent({
        id: id,
        kind: 'cancelled',
        reliability: 'confirmed',
        atEpochMillis: Date.now(),
        payload: payload,
        message: null
      });
      valid = await reminderAgentManager.getAllValidReminders();
    }

    // A one-shot reminder can remain valid after appearing until the user
    // closes it. Expired reminders are actively canceled before quota checks.
    if (valid.length >= this.maxScheduled()) {
      return this.scheduleResult(id, 'notScheduled', 'capacityReached', null, null);
    }

    const notificationId = this.allocateNotificationId(valid);
    const nativeRequest = this.makeReminderRequest(
      fireAt,
      title,
      body,
      customRingUri,
      snoozeMillis,
      notificationId
    );
    let reminderId: number;
    let soundFallback = false;
    try {
      reminderId = await reminderAgentManager.publishReminder(nativeRequest);
    } catch (error) {
      if (this.errorCode(error) === 1700001) {
        return this.scheduleResult(id, 'notScheduled', 'authorizationDenied', null, null);
      }
      if (this.errorCode(error) === 1700002) {
        return this.scheduleResult(id, 'notScheduled', 'capacityOrEntitlementUnknown', null, null);
      }
      if (customRingUri === null) {
        await this.appendErrorEvent(id, payload, error);
        return this.scheduleResult(id, 'notScheduled', 'platformError', null, null);
      }
      try {
        reminderId = await reminderAgentManager.publishReminder(this.makeReminderRequest(
          fireAt,
          title,
          body,
          null,
          snoozeMillis,
          notificationId
        ));
        soundFallback = true;
      } catch (fallbackError) {
        if (this.errorCode(fallbackError) === 1700001) {
          return this.scheduleResult(id, 'notScheduled', 'authorizationDenied', null, null);
        }
        if (this.errorCode(fallbackError) === 1700002) {
          return this.scheduleResult(id, 'notScheduled', 'capacityOrEntitlementUnknown', null, null);
        }
        await this.appendErrorEvent(id, payload, fallbackError);
        return this.scheduleResult(id, 'notScheduled', 'platformError', null, null);
      }
    }

    const record: NativeAlarmRecord = {
      id: id,
      reminderId: reminderId,
      platformId: String(reminderId),
      fireAtEpochMillis: fireAt,
      notificationId: notificationId,
      title: title,
      body: body,
      soundAsset: soundFallback ? null : customRingUri,
      payload: payload
    };
    this.state.records = this.state.records.filter((saved) => saved.id !== id);
    this.state.records.push(record);
    try {
      // Persist the system-assigned reminderId before claiming schedule success.
      await this.persistState();
    } catch (error) {
      this.state.records = this.state.records.filter((saved) => saved.reminderId !== reminderId);
      try {
        await reminderAgentManager.cancelReminder(reminderId);
      } catch (_cancelError) {
        // The next reconciliation will discover an untracked system reminder.
      }
      await this.appendErrorEvent(id, payload, error);
      return this.scheduleResult(id, 'notScheduled', 'platformError', null, null);
    }

    await this.appendEvent({
      id: id,
      kind: 'scheduled',
      reliability: 'confirmed',
      atEpochMillis: Date.now(),
      payload: payload,
      message: null
    });
    return this.scheduleResult(
      id,
      soundFallback ? 'degraded' : 'scheduled',
      soundFallback ? 'soundFallback' : null,
      fireAt,
      String(reminderId)
    );
  }

  private makeReminderRequest(
    fireAtEpochMillis: number,
    title: string,
    body: string | null,
    customRingUri: string | null,
    snoozeMillis: number | null,
    notificationId: number
  ): reminderAgentManager.ReminderRequestCalendar {
    const date = new Date(fireAtEpochMillis);
    const closeButton: reminderAgentManager.ActionButton = {
      title: 'Close',
      type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE
    };
    const buttons: Array<reminderAgentManager.ActionButton> = [closeButton];
    if (snoozeMillis !== null) {
      buttons.push({
        title: 'Snooze',
        type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_SNOOZE
      });
    }
    const request: reminderAgentManager.ReminderRequestCalendar = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: {
        year: date.getFullYear(),
        month: date.getMonth() + 1,
        day: date.getDate(),
        hour: date.getHours(),
        minute: date.getMinutes(),
        second: date.getSeconds()
      },
      title: title,
      content: body ?? '',
      notificationId: notificationId,
      groupId: REMINDER_GROUP_ID,
      actionButton: buttons as [
        reminderAgentManager.ActionButton?,
        reminderAgentManager.ActionButton?,
        reminderAgentManager.ActionButton?
      ],
      snoozeTimes: snoozeMillis === null ? 0 : 1,
      timeInterval: snoozeMillis === null ? 0 : Math.max(30, Math.ceil(snoozeMillis / 1000)),
      ringDuration: this.state.ringDurationSeconds,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION,
      wantAgent: {
        pkgName: this.bundleName,
        abilityName: this.abilityName
      }
    };
    if (customRingUri !== null) {
      request.customRingUri = customRingUri;
    }
    return request;
  }

  private allocateNotificationId(valid: Array<reminderAgentManager.ReminderInfo>): number {
    const used = new Set<number>();
    for (const info of valid) {
      const notificationId = info.reminderReq.notificationId;
      if (typeof notificationId === 'number') {
        used.add(notificationId);
      }
    }
    for (const record of this.state.records) {
      used.add(record.notificationId);
    }
    let candidate = this.state.nextNotificationId;
    for (let attempts = 0; attempts < 2147483646; attempts++) {
      if (candidate < 1 || candidate > 2147483647) {
        candidate = 1;
      }
      this.state.nextNotificationId = candidate === 2147483647 ? 1 : candidate + 1;
      if (!used.has(candidate)) {
        return candidate;
      }
      candidate = this.state.nextNotificationId;
    }
    return Math.floor(Math.random() * 2147483646) + 1;
  }

  private async cancel(id: string, platformId: string | null): Promise<boolean> {
    if (id.length === 0) {
      return false;
    }
    const record = this.state.records.find((saved) => saved.id === id);
    const targetPlatformId = platformId ?? record?.platformId ?? null;
    if (targetPlatformId === null) {
      return true;
    }
    const reminderId = this.parsePlatformId(targetPlatformId);
    if (reminderId === null) {
      return false;
    }
    try {
      await reminderAgentManager.cancelReminder(reminderId);
    } catch (error) {
      if (this.errorCode(error) !== 1700003) {
        await this.appendErrorEvent(id, record?.payload ?? ({} as ESObject), error);
        return false;
      }
      if (await this.systemHasReminder(reminderId)) {
        return false;
      }
    }
    this.state.records = this.state.records.filter((saved) => saved.reminderId !== reminderId);
    await this.persistState();
    await this.appendEvent({
      id: id,
      kind: 'cancelled',
      reliability: 'confirmed',
      atEpochMillis: Date.now(),
      payload: record?.payload ?? ({} as ESObject),
      message: null
    });
    return true;
  }

  private async scheduled(): Promise<Array<ESObject>> {
    const allValid = await this.cleanupExpiredReminders();
    const valid = allValid.filter((info) => info.reminderReq.groupId === REMINDER_GROUP_ID);
    const validIds = new Set<number>();
    const byReminderId = new Map<number, NativeAlarmRecord>();
    this.state.records.forEach((record) => byReminderId.set(record.reminderId, record));
    valid.forEach((info) => validIds.add(info.reminderId));

    const removed = this.state.records.filter((record) => !validIds.has(record.reminderId));
    for (const record of removed) {
      this.state.records = this.state.records.filter((saved) => saved.reminderId !== record.reminderId);
      if (record.fireAtEpochMillis <= Date.now()) {
        await this.appendEvent({
          id: record.id,
          kind: 'fired',
          reliability: 'inferred',
          atEpochMillis: Date.now(),
          payload: record.payload,
          message: null
        });
      }
      await this.appendEvent({
        id: record.id,
        kind: 'removed',
        reliability: 'confirmed',
        atEpochMillis: Date.now(),
        payload: record.payload,
        message: null
      });
    }
    if (removed.length > 0) {
      await this.persistState();
    }

    const result: Array<ESObject> = [];
    for (const info of valid) {
      const record = byReminderId.get(info.reminderId);
      if (info.reminderReq.reminderType !== reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR) {
        continue;
      }
      const request = info.reminderReq as reminderAgentManager.ReminderRequestCalendar;
      const fireAt = record?.fireAtEpochMillis ?? this.epochFromDateTime(request.dateTime);
      result.push({
        id: record?.id ?? `ohos:${info.reminderId}`,
        fireAtEpochMillis: fireAt,
        scheduler: 'system',
        ringer: 'system',
        exact: false,
        systemVerified: true,
        payload: record?.payload ?? ({} as ESObject),
        platformId: String(info.reminderId)
      } as ESObject);
    }
    return result;
  }

  private async cleanupExpiredReminders(): Promise<Array<reminderAgentManager.ReminderInfo>> {
    const valid = await reminderAgentManager.getAllValidReminders();
    const now = Date.now();
    let changed = false;
    for (const info of valid) {
      const request = info.reminderReq as reminderAgentManager.ReminderRequestCalendar;
      if (request.reminderType !== reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR ||
        request.groupId !== REMINDER_GROUP_ID) {
        continue;
      }
      const fireAt = this.epochFromDateTime(request.dateTime);
      if (fireAt > now) {
        continue;
      }
      try {
        await reminderAgentManager.cancelReminder(info.reminderId);
      } catch (error) {
        if (this.errorCode(error) !== 1700003) {
          continue;
        }
      }
      const record = this.state.records.find((saved) => saved.reminderId === info.reminderId);
      this.state.records = this.state.records.filter((saved) => saved.reminderId !== info.reminderId);
      changed = true;
      if (record !== undefined) {
        await this.appendEvent({
          id: record.id,
          kind: 'fired',
          reliability: 'inferred',
          atEpochMillis: now,
          payload: record.payload,
          message: null
        });
        await this.appendEvent({
          id: record.id,
          kind: 'removed',
          reliability: 'confirmed',
          atEpochMillis: now,
          payload: record.payload,
          message: null
        });
      }
    }
    if (changed) {
      await this.persistState();
      return reminderAgentManager.getAllValidReminders();
    }
    return valid;
  }

  private async systemHasReminder(reminderId: number): Promise<boolean> {
    const valid = await reminderAgentManager.getAllValidReminders();
    return valid.some((info) => info.reminderId === reminderId);
  }

  private epochFromDateTime(dateTime: reminderAgentManager.LocalDateTime): number {
    return new Date(
      dateTime.year,
      dateTime.month - 1,
      dateTime.day,
      dateTime.hour,
      dateTime.minute,
      dateTime.second ?? 0
    ).getTime();
  }

  private parsePlatformId(platformId: string): number | null {
    if (!/^[0-9]+$/.test(platformId)) {
      return null;
    }
    const reminderId = Number(platformId);
    return Number.isSafeInteger(reminderId) && reminderId >= 0 ? reminderId : null;
  }

  private scheduleResult(
    id: string,
    outcome: string,
    reason: string | null,
    scheduledAt: number | null,
    platformId: string | null
  ): ESObject {
    return {
      id: id,
      outcome: outcome,
      scheduler: 'system',
      ringer: 'system',
      scheduledAtEpochMillis: scheduledAt,
      exact: false,
      reason: reason,
      constraints: this.constraints(),
      platformId: platformId
    } as ESObject;
  }

  private constraints(): Array<ESObject> {
    return [
      this.constraint('silentSwitch', false, null, 'No public hardware silent-switch query.'),
      this.constraint('dnd', false, null, 'No public DND audibility query.'),
      this.constraint('alarmVolume', false, null, 'No public alarm-volume query.'),
      this.constraint('channelMuted', false, null, 'SERVICE_INFORMATION does not guarantee audible output.'),
      this.constraint('batteryRestricted', false, null, 'No reliable restriction query for this reminder backend.'),
      this.constraint('timeZoneFollow', true, false, 'The backend receives a fixed local date/time.')
    ];
  }

  private constraint(
    kind: string,
    detectable: boolean,
    satisfied: boolean | null,
    detail: string
  ): ESObject {
    return {
      kind: kind,
      detectable: detectable,
      satisfied: satisfied,
      detail: detail
    } as ESObject;
  }

  // Return Object rather than ESObject: ArkTS rejects an ESObject-typed value
  // in an inferred variable position, so callers must receive a static type.
  private mapValue(value: ESObject | null | undefined, key: string): Object | null {
    if (value === null || value === undefined) {
      return null;
    }
    if (value instanceof Map) {
      const map = value as Map<string, Object | null>;
      const entry: Object | null | undefined = map.get(key);
      return entry === undefined ? null : entry;
    }
    const entry: Object | null | undefined = value[key];
    return entry === undefined ? null : entry;
  }

  private cloneMap(value: ESObject | null | undefined): Object {
    if (value === null || value === undefined || typeof value !== 'object') {
      return {} as ESObject;
    }
    try {
      if (value instanceof Map) {
        const plainObject: Record<string, Object> = {};
        (value as Map<string, ESObject>).forEach((entryValue: ESObject, entryKey: string) => {
          plainObject[entryKey] = this.toPlainCodecValue(entryValue);
        });
        return plainObject as ESObject;
      }
      return this.toPlainCodecValue(value);
    } catch (_error) {
      return {} as ESObject;
    }
  }

  private toPlainCodecValue(value: ESObject): ESObject {
    if (value instanceof Map) {
      const plainObject: Record<string, Object> = {};
      (value as Map<string, ESObject>).forEach((entryValue: ESObject, entryKey: string) => {
        plainObject[entryKey] = this.toPlainCodecValue(entryValue);
      });
      return plainObject as ESObject;
    }
    if (Array.isArray(value)) {
      const items = value as Array<Object>;
      const mapped: Array<Object> = [];
      for (let i = 0; i < items.length; i++) {
        mapped.push(this.toPlainCodecValue(items[i]));
      }
      return mapped as ESObject;
    }
    if (value !== null && typeof value === 'object') {
      return JSON.parse(JSON.stringify(value)) as ESObject;
    }
    return value;
  }

  private async appendEvent(event: NativeEventRecord): Promise<void> {
    this.state.journal.push(event);
    if (this.state.journal.length > MAX_JOURNAL_EVENTS) {
      this.state.journal.splice(0, this.state.journal.length - MAX_JOURNAL_EVENTS);
    }
    await this.persistState();
    if (this.eventSink !== null) {
      if (this.replayingEvents) {
        this.pendingLiveEvents.push(event);
      } else {
        this.eventSink.success(event as ESObject);
      }
    }
  }

  private async appendErrorEvent(id: string, payload: ESObject, error: ESObject): Promise<void> {
    await this.appendEvent({
      id: id,
      kind: 'error',
      reliability: 'confirmed',
      atEpochMillis: Date.now(),
      payload: payload,
      message: this.errorMessage(error)
    });
  }

  private createEventsHandler(): StreamHandler {
    return {
      onListen: (_arguments: ESObject, sink: EventSink): void => {
        this.eventSink = sink;
        this.replayingEvents = true;
        this.pendingLiveEvents = [];
        this.replayJournal(sink).catch(() => {
          this.replayingEvents = false;
        });
      },
      onCancel: (_arguments: ESObject): void => {
        this.eventSink = null;
        this.replayingEvents = false;
        this.pendingLiveEvents = [];
      }
    } as StreamHandler;
  }

  private async replayJournal(sink: EventSink): Promise<void> {
    await this.ensureStateLoaded();
    for (const event of this.state.journal) {
      sink.success(event as ESObject);
    }
    this.replayingEvents = false;
    const pending = this.pendingLiveEvents;
    this.pendingLiveEvents = [];
    for (const event of pending) {
      sink.success(event as ESObject);
    }
  }

  private createEnvironmentHandler(): StreamHandler {
    return {
      onListen: (_arguments: ESObject, sink: EventSink): void => {
        this.environmentSink = sink;
        const pending = this.pendingEnvironmentEvents;
        this.pendingEnvironmentEvents = [];
        for (const event of pending) {
          sink.success(event);
        }
      },
      onCancel: (_arguments: ESObject): void => {
        this.environmentSink = null;
      }
    } as StreamHandler;
  }

  private registerAbilityLifecycleCallback(): void {
    if (this.lifecycleCallbackId !== null || this.applicationContext === null) {
      return;
    }
    try {
      const callback = new PermissionStatusLifecycleCallback(() => {
        this.initializePermissionSnapshot();
      });
      const context = this.applicationContext as common.ApplicationContext;
      this.lifecycleCallbackId = context.on('abilityLifecycle', callback);
      this.lifecycleCallback = callback;
    } catch (_error) {
      // AbilityAware callbacks still provide a permission-status checkpoint.
    }
  }

  private removeAbilityLifecycleCallback(): void {
    if (this.lifecycleCallbackId === null || this.applicationContext === null) {
      return;
    }
    try {
      const context = this.applicationContext as common.ApplicationContext;
      context.off('abilityLifecycle', this.lifecycleCallbackId).catch(() => {
        // The application context may already be tearing down.
      });
    } catch (_error) {
      // Best-effort cleanup.
    }
    this.lifecycleCallbackId = null;
    this.lifecycleCallback = null;
  }

  private async subscribeToEnvironmentEvents(): Promise<void> {
    if (this.commonEventSubscriber !== null) {
      return;
    }
    const subscribeInfo: commonEventManager.CommonEventSubscribeInfo = {
      events: [
        commonEventManager.Support.COMMON_EVENT_TIMEZONE_CHANGED,
        commonEventManager.Support.COMMON_EVENT_TIME_CHANGED
      ]
    };
    try {
      const subscriber = await commonEventManager.createSubscriber(subscribeInfo);
      this.commonEventSubscriber = subscriber;
      commonEventManager.subscribe(subscriber, (error, data) => {
        if (error) {
          return;
        }
        if (data.event === commonEventManager.Support.COMMON_EVENT_TIMEZONE_CHANGED) {
          this.emitEnvironment('timeZoneChanged');
        } else if (data.event === commonEventManager.Support.COMMON_EVENT_TIME_CHANGED) {
          this.emitEnvironment('timeChanged');
        }
      });
    } catch (_error) {
      // Unsupported or denied common-event subscriptions remain unavailable.
    }
  }

  private unsubscribeFromEnvironmentEvents(): void {
    if (this.commonEventSubscriber === null) {
      return;
    }
    try {
      commonEventManager.unsubscribe(this.commonEventSubscriber);
    } catch (_error) {
      // Best-effort cleanup.
    }
    this.commonEventSubscriber = null;
  }

  private emitEnvironment(kind: string): void {
    if (this.environmentSink !== null) {
      this.environmentSink.success(kind);
    } else {
      this.pendingEnvironmentEvents.push(kind);
    }
  }

  private async initializePermissionSnapshot(): Promise<void> {
    try {
      await this.ensureStateLoaded();
      const enabled = notificationManager.isNotificationEnabledSync();
      await this.recordNotificationSnapshot(enabled);
    } catch (_error) {
      // Permission status is optional environment information.
    }
  }

  private async recordNotificationSnapshot(enabled: boolean): Promise<void> {
    const previous = this.state.lastNotificationEnabled;
    this.state.lastNotificationEnabled = enabled;
    await this.persistState();
    if (previous !== null && previous !== enabled) {
      this.emitEnvironment(enabled ? 'permissionGranted' : 'permissionRevokedSuspected');
    }
  }

  private async subscribeToReminderStateIfAvailable(): Promise<void> {
    if (this.reminderStateSubscribed || deviceInfo.sdkApiVersion < 23) {
      return;
    }
    // subscribeReminderState is the only way to observe the reminder card's
    // close/snooze buttons. It is declared from API 23, so the build must use an
    // SDK that declares it (the pinned Flutter engine already needs API 26).
    try {
      await reminderAgentManager.subscribeReminderState((states: Array<ReminderStateEvent>) => {
        this.handleReminderStates(states).catch(() => {
          // A callback must not escape into the system service.
        });
      });
      this.reminderStateSubscribed = true;
    } catch (_error) {
      // Button state callbacks are best effort and unavailable on API 12-22.
    }
  }

  private async handleReminderStates(states: Array<ReminderStateEvent>): Promise<void> {
    await this.ensureStateLoaded();
    for (let i = 0; i < states.length; i++) {
      const state: ReminderStateEvent = states[i];
      const reminderId = Number(state.reminderId);
      const record = this.state.records.find((saved) => saved.reminderId === reminderId);
      if (record === undefined) {
        continue;
      }
      const buttonType = Number(state.buttonType);
      // isMessageResent=true means the same tap is being replayed to a newly
      // registered callback, not a second user action.
      if (state.isMessageResent === true) {
        continue;
      }
      if (buttonType === reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE) {
        await this.appendEvent({
          id: record.id,
          kind: 'stopped',
          reliability: 'bestEffort',
          atEpochMillis: Date.now(),
          payload: record.payload,
          message: null
        });
      } else if (buttonType === reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_SNOOZE) {
        await this.appendEvent({
          id: record.id,
          kind: 'snoozed',
          reliability: 'bestEffort',
          atEpochMillis: Date.now(),
          payload: record.payload,
          message: null
        });
      }
    }
  }

  private errorCode(error: ESObject): number {
    return Number(error?.code ?? -1);
  }

  private errorMessage(error: ESObject): string {
    if (typeof error?.message === 'string') {
      return error.message as string;
    }
    return String(error);
  }
}
