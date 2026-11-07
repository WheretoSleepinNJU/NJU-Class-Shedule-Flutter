package com.lilystudio.wheretosleepinnju.widget;

import org.json.JSONArray;
import org.json.JSONObject;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.Date;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Widget 课表数据包。
 *
 * 对标 iOS 端 {@code WidgetScheduleData}，字段来自 Flutter 端
 * {@code WidgetScheduleData.toJson()}，通过 MethodChannel 下发。
 */
public class WidgetScheduleData {

    public static final int DEFAULT_APPROACHING_MINUTES = 15;
    public static final int DEFAULT_TOMORROW_PREVIEW_HOUR = 21;

    public final String version;
    public final String timestamp;
    public final String schoolId;
    public final String schoolName;
    public final SchoolTimeTemplate timeTemplate;
    public final int currentWeek;
    public final int currentWeekDay;
    public final String semesterName;
    public final List<WidgetCourse> todayCourses;
    public final List<WidgetCourse> tomorrowCourses;
    /** key 为星期（1-7），与 iOS 端一致，JSON 中是字符串键。 */
    public final Map<Integer, List<WidgetCourse>> weekSchedule;
    public final int weekCourseCount;
    public final boolean hasCoursesToday;
    public final boolean hasCoursesTomorrow;
    public final String dataSource;
    public final int totalCourses;
    public final String lastUpdateTime;
    public final Integer approachingMinutes;
    public final Integer tomorrowPreviewHour;
    /** 固定在同步日期起的八天快照，原生刷新不会延长缓存期限。 */
    public final Map<String, DaySnapshot> days;

    public static class DaySnapshot {
        public final int week;
        public final List<WidgetCourse> courses;

        DaySnapshot(int week, List<WidgetCourse> courses) {
            this.week = week;
            this.courses = courses;
        }
    }

    public WidgetScheduleData(String version,
                              String timestamp,
                              String schoolId,
                              String schoolName,
                              SchoolTimeTemplate timeTemplate,
                              int currentWeek,
                              int currentWeekDay,
                              String semesterName,
                              List<WidgetCourse> todayCourses,
                              List<WidgetCourse> tomorrowCourses,
                              Map<Integer, List<WidgetCourse>> weekSchedule,
                              int weekCourseCount,
                              boolean hasCoursesToday,
                              boolean hasCoursesTomorrow,
                              String dataSource,
                              int totalCourses,
                              String lastUpdateTime,
                              Integer approachingMinutes,
                              Integer tomorrowPreviewHour) {
        this(version, timestamp, schoolId, schoolName, timeTemplate, currentWeek,
                currentWeekDay, semesterName, todayCourses, tomorrowCourses, weekSchedule,
                weekCourseCount, hasCoursesToday, hasCoursesTomorrow, dataSource, totalCourses,
                lastUpdateTime, approachingMinutes, tomorrowPreviewHour,
                buildDays(timestamp, lastUpdateTime, currentWeek, weekSchedule,
                        todayCourses, tomorrowCourses, null));
    }

    private WidgetScheduleData(String version, String timestamp, String schoolId,
                               String schoolName, SchoolTimeTemplate timeTemplate,
                               int currentWeek, int currentWeekDay, String semesterName,
                               List<WidgetCourse> todayCourses, List<WidgetCourse> tomorrowCourses,
                               Map<Integer, List<WidgetCourse>> weekSchedule, int weekCourseCount,
                               boolean hasCoursesToday, boolean hasCoursesTomorrow, String dataSource,
                               int totalCourses, String lastUpdateTime, Integer approachingMinutes,
                               Integer tomorrowPreviewHour, Map<String, DaySnapshot> days) {
        this.version = version;
        this.timestamp = timestamp;
        this.schoolId = schoolId;
        this.schoolName = schoolName;
        this.timeTemplate = timeTemplate;
        this.currentWeek = currentWeek;
        this.currentWeekDay = currentWeekDay;
        this.semesterName = semesterName;
        this.todayCourses = todayCourses == null ? new ArrayList<WidgetCourse>() : todayCourses;
        this.tomorrowCourses = tomorrowCourses == null ? new ArrayList<WidgetCourse>() : tomorrowCourses;
        this.weekSchedule = weekSchedule == null
                ? new HashMap<Integer, List<WidgetCourse>>() : weekSchedule;
        this.weekCourseCount = weekCourseCount;
        this.hasCoursesToday = hasCoursesToday;
        this.hasCoursesTomorrow = hasCoursesTomorrow;
        this.dataSource = dataSource;
        this.totalCourses = totalCourses;
        this.lastUpdateTime = lastUpdateTime;
        this.approachingMinutes = approachingMinutes;
        this.tomorrowPreviewHour = tomorrowPreviewHour;
        this.days = days;
    }

    public static WidgetScheduleData fromJson(JSONObject json) {
        if (json == null) {
            return null;
        }

        SchoolTimeTemplate template = SchoolTimeTemplate.fromJson(json.optJSONObject("timeTemplate"));
        if (template == null) {
            // 没有时间模板时后续所有时间计算都无从谈起，直接视为无效数据。
            return null;
        }

        Map<Integer, List<WidgetCourse>> weekSchedule = new HashMap<>();
        JSONObject weekScheduleJson = json.optJSONObject("weekSchedule");
        if (weekScheduleJson != null) {
            Iterator<String> keys = weekScheduleJson.keys();
            while (keys.hasNext()) {
                String key = keys.next();
                try {
                    int weekDay = Integer.parseInt(key);
                    weekSchedule.put(weekDay,
                            WidgetCourse.listFromJson(weekScheduleJson.optJSONArray(key)));
                } catch (NumberFormatException ignored) {
                    // 非法键直接跳过，不影响其余数据
                }
            }
        }

        List<WidgetCourse> todayCourses =
                WidgetCourse.listFromJson(json.optJSONArray("todayCourses"));
        List<WidgetCourse> tomorrowCourses =
                WidgetCourse.listFromJson(json.optJSONArray("tomorrowCourses"));

        return new WidgetScheduleData(
                JsonUtils.optString(json, "version", "2.0"),
                JsonUtils.optString(json, "timestamp", null),
                JsonUtils.optString(json, "schoolId", ""),
                JsonUtils.optString(json, "schoolName", ""),
                template,
                json.optInt("currentWeek", 1),
                json.optInt("currentWeekDay", 1),
                JsonUtils.optString(json, "semesterName", ""),
                todayCourses,
                tomorrowCourses,
                weekSchedule,
                json.optInt("weekCourseCount", 0),
                json.optBoolean("hasCoursesToday", !todayCourses.isEmpty()),
                json.optBoolean("hasCoursesTomorrow", !tomorrowCourses.isEmpty()),
                JsonUtils.optString(json, "dataSource", "local"),
                json.optInt("totalCourses", 0),
                JsonUtils.optString(json, "lastUpdateTime", null),
                JsonUtils.optInteger(json, "approachingMinutes"),
                JsonUtils.optInteger(json, "tomorrowPreviewHour"),
                buildDays(JsonUtils.optString(json, "timestamp", null),
                        JsonUtils.optString(json, "lastUpdateTime", null),
                        json.optInt("currentWeek", 1), weekSchedule, todayCourses,
                        tomorrowCourses, json.optJSONArray("semesterCourses"))
        );
    }

    private static Map<String, DaySnapshot> buildDays(String timestamp, String lastUpdateTime,
                                                      int currentWeek,
                                                      Map<Integer, List<WidgetCourse>> weekSchedule,
                                                      List<WidgetCourse> todayCourses,
                                                      List<WidgetCourse> tomorrowCourses,
                                                      JSONArray semesterJson) {
        Map<String, DaySnapshot> days = new HashMap<>();
        Date sourceDate = WidgetStateResolver.parseIsoDate(timestamp);
        if (sourceDate == null) sourceDate = WidgetStateResolver.parseIsoDate(lastUpdateTime);
        if (sourceDate == null) return days;

        List<WidgetCourse> semester = semesterJson == null ? null
                : WidgetCourse.listFromJson(semesterJson);
        Calendar day = Calendar.getInstance();
        day.setTime(sourceDate);
        int sourceWeekDay = WidgetStateResolver.isoWeekDay(sourceDate);
        for (int offset = 0; offset < 8; offset++) {
            int weekDay = WidgetStateResolver.isoWeekDay(day.getTime());
            int week = currentWeek + (sourceWeekDay - 1 + offset) / 7;
            List<WidgetCourse> courses = new ArrayList<>();
            if (semester != null) {
                for (WidgetCourse course : semester) {
                    // 与 Flutter 的筛选一致：空周次列表表示没有排课。
                    if (course.weekDay == weekDay && course.weeks.contains(week)) {
                        courses.add(course);
                    }
                }
            } else if (offset == 0) {
                if (todayCourses != null) courses.addAll(todayCourses);
            } else if (offset == 1) {
                if (tomorrowCourses != null) courses.addAll(tomorrowCourses);
            } else if (week == currentWeek && weekSchedule != null
                    && weekSchedule.containsKey(weekDay)) {
                courses.addAll(weekSchedule.get(weekDay));
            } else {
                // 旧版只有当周数据，无法据此推断下一周的空课日。
                day.add(Calendar.DAY_OF_MONTH, 1);
                continue;
            }
            WidgetStateResolver.sortByStartPeriod(courses);
            days.put(dateKey(day.getTime()), new DaySnapshot(week, courses));
            day.add(Calendar.DAY_OF_MONTH, 1);
        }
        return days;
    }

    static String dateKey(Date date) {
        return new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(date);
    }

    public int resolveApproachingMinutes() {
        if (approachingMinutes == null || approachingMinutes <= 0) {
            return DEFAULT_APPROACHING_MINUTES;
        }
        return approachingMinutes;
    }

    public int resolveTomorrowPreviewHour() {
        if (tomorrowPreviewHour == null || tomorrowPreviewHour < 0 || tomorrowPreviewHour > 23) {
            return DEFAULT_TOMORROW_PREVIEW_HOUR;
        }
        return tomorrowPreviewHour;
    }

    public List<WidgetCourse> coursesForWeekDay(int weekDay) {
        List<WidgetCourse> courses = weekSchedule.get(weekDay);
        return courses == null ? Collections.<WidgetCourse>emptyList() : courses;
    }

    /** 基于当前实例复制并替换今日 / 明日课程，用于跨天归一化。 */
    public WidgetScheduleData copyWithDay(int newCurrentWeek,
                                          int newCurrentWeekDay,
                                          List<WidgetCourse> newTodayCourses,
                                          List<WidgetCourse> newTomorrowCourses) {
        return new WidgetScheduleData(
                version,
                timestamp,
                schoolId,
                schoolName,
                timeTemplate,
                newCurrentWeek,
                newCurrentWeekDay,
                semesterName,
                newTodayCourses,
                newTomorrowCourses,
                weekSchedule,
                weekCourseCount,
                newTodayCourses != null && !newTodayCourses.isEmpty(),
                newTomorrowCourses != null && !newTomorrowCourses.isEmpty(),
                dataSource,
                totalCourses,
                lastUpdateTime,
                approachingMinutes,
                tomorrowPreviewHour,
                days
        );
    }
}
