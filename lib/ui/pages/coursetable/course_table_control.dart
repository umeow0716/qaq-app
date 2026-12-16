import 'package:flutter/material.dart';
import 'package:qaq_app/src/config/app_colors.dart';
import 'package:qaq_app/src/model/coursetable/course_table_json.dart';
import 'package:qaq_app/src/r.dart';

class CourseTableControl {
  bool isHideSaturday = false;
  bool isHideSunday = false;
  bool isHideUnKnown = false;
  bool isHideN = false;
  bool isHideA = false;
  bool isHideB = false;
  bool isHideC = false;
  bool isHideD = false;
  CourseTableJson? courseTable;
  List<String> dayStringList = [
    R.current.Monday,
    R.current.Tuesday,
    R.current.Wednesday,
    R.current.Thursday,
    R.current.Friday,
    R.current.Saturday,
    R.current.Sunday,
    R.current.UnKnown,
  ];
  List<String> timeList = [
    "08:10 - 09:00",
    "09:10 - 10:00",
    "10:10 - 11:00",
    "11:10 - 12:00",
    "12:10 - 13:00",
    "13:10 - 14:00",
    "14:10 - 15:00",
    "15:10 - 16:00",
    "16:10 - 17:00",
    "17:10 - 18:00",
    "18:30 - 19:20",
    "19:20 - 20:10",
    "20:20 - 21:10",
    "21:10 - 22:00",
  ];

  List<String> sectionStringList = ["1", "2", "3", "4", "N", "5", "6", "7", "8", "9", "A", "B", "C", "D"];
  static int dayLength = 8;
  static int sectionLength = 14;
  final Map<String, Color> colorMap = <String, Color>{};

  void set(CourseTableJson value) {
    courseTable = value;
    isHideSaturday = !value.isDayInCourseTable(Day.Saturday);
    isHideSunday = !value.isDayInCourseTable(Day.Sunday);
    isHideUnKnown = !value.isDayInCourseTable(Day.UnKnown);
    isHideN = !value.isSectionNumberInCourseTable(SectionNumber.T_N);
    isHideA = !value.isSectionNumberInCourseTable(SectionNumber.T_A);
    isHideB = !value.isSectionNumberInCourseTable(SectionNumber.T_B);
    isHideC = !value.isSectionNumberInCourseTable(SectionNumber.T_C);
    isHideD = !value.isSectionNumberInCourseTable(SectionNumber.T_D);
    isHideA &= (isHideB & isHideC & isHideD);
    isHideB &= (isHideC & isHideD);
    isHideC &= isHideD;
    _initColorList();
  }

  List<int> get getDayIntList {
    List<int> intList = [];
    for (int i = 0; i < dayLength; i++) {
      if (isHideSaturday && i == 5) continue;
      if (isHideSunday && i == 6) continue;
      if (isHideUnKnown && i == 7) continue;
      intList.add(i);
    }
    return intList;
  }

  CourseInfoJson? getCourseInfo(int intDay, int intNumber) {
    final day = Day.values[intDay];
    final number = SectionNumber.values[intNumber];

    if (courseTable == null) {
      return null;
    }

    return courseTable?.courseInfoMap[day]?[number];
  }

  Color getCourseInfoColor(int intDay, int intNumber) {
    final courseInfo = getCourseInfo(intDay, intNumber);

    for (final key in colorMap.keys) {
      if (courseInfo != null) {
        if (key == courseInfo.main.course.id) {
          return colorMap[key] ?? Colors.white;
        }
      }
    }

    return Colors.white;
  }

  void _initColorList() {
    colorMap.clear();
    final table = courseTable;
    if (table == null) return;
    final courseInfoList = table.getCourseIdList();
    final colorCount = courseInfoList.length;
    if (colorCount == 0) return;

    final colors = AppColors.courseTableColors.toList()..shuffle();

    for (int i = 0; i < colorCount; i++) {
      colorMap[courseInfoList[i]] = colors[i % colors.length];
    }
  }

  List<int> get getSectionIntList {
    List<int> intList = [];
    for (int i = 0; i < sectionLength; i++) {
      if (isHideN && i == 4) continue;
      if (isHideA && i == 10) continue;
      if (isHideB && i == 11) continue;
      if (isHideC && i == 12) continue;
      if (isHideD && i == 13) continue;
      intList.add(i);
    }
    return intList;
  }

  /// Consecutive periods in the same room form one item on compact widgets.
  List<Map<String, Object>> widgetLessons() {
    final lessons = <Map<String, Object>>[];
    for (var day = 0; day < 7; day++) {
      String? previous;
      for (var section = 0; section < timeList.length; section++) {
        final info = getCourseInfo(day, section)?.main;
        if (info == null || info.course.name.trim().isEmpty) {
          previous = null;
          continue;
        }
        final room = info.getClassroomName();
        final key = '${info.course.id}/${info.course.name}/$room';
        final times = timeList[section].split(' - ');
        if (previous == key) {
          lessons.last['end'] = times.last;
        } else {
          lessons.add({
            'day': day + 1,
            'start': times.first,
            'end': times.last,
            'name': info.course.name,
            'room': room,
          });
        }
        previous = key;
      }
    }
    return lessons;
  }

  String getDayString(int day) {
    return dayStringList[day];
  }

  String getTimeString(int time) {
    return timeList[time];
  }

  String getSectionString(int section) {
    return sectionStringList[section];
  }
}
