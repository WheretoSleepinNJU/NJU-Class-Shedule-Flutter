Pod::Spec.new do |s|
  s.name             = 'system_alarm'
  s.version          = '0.1.0'
  s.summary          = 'Cross-platform system alarm scheduling for Flutter.'
  s.description      = 'Schedules alarms using AlarmKit or local notifications on iOS.'
  s.homepage         = 'https://example.invalid/system_alarm'
  s.license          = { :type => 'MIT' }
  s.author           = { 'system_alarm' => 'maintainers@example.invalid' }
  s.source           = { :path => '.' }

  s.ios.deployment_target = '15.0'
  s.swift_version = '5.0'

  s.source_files = [
    'Classes/*.swift',
    'Classes/HostIntegration/SystemAlarmMetadata.swift'
  ]
  s.preserve_paths = 'Classes/HostIntegration/SystemAlarmLiveActivity.swift'
  s.frameworks = 'UIKit', 'UserNotifications', 'AVFoundation'
  s.weak_frameworks = 'AlarmKit', 'ActivityKit', 'AppIntents'
  s.dependency 'Flutter'
end
