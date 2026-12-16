import 'package:qaq_app/src/controllers/calendar_controller.dart';
import 'package:qaq_app/src/model/course/course_class_json.dart';
import 'package:qaq_app/src/model/course/course_score_json.dart';
import 'package:qaq_app/src/model/coursetable/course_table_json.dart';
import 'package:qaq_app/src/model/ntut/ntut_calendar_json.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/util/language_util.dart';

/// Created per demo route. These records never enter the signed-in user's cache.
class DemoTerm {
  final CourseTableJson table;
  final List<CourseScoreInfoJson> scores = [];
  final Map<String, String> times = {};
  final Map<String, Set<int>> completed = {};
  final RankJson rank;
  final String label;

  DemoTerm(int term)
    : label = '114-$term',
      rank = RankJson(
        course: RankItemJson(rank: term == 1 ? 8 : 5, total: 50, percentage: term == 1 ? 16 : 10),
        department: RankItemJson(rank: term == 1 ? 21 : 12, total: 150, percentage: term == 1 ? 14 : 8),
      ),
      table = CourseTableJson(
        studentId: 'QAQ-DEMO',
        studentName: R.current.demoStudent,
        courseSemester: SemesterJson(year: '114', semester: '$term'),
      ) {
    final english = LanguageUtil.getLangIndex() == LangEnum.en;
    void add(Day day, String periods, int credits, String room, String zh, String en, int grade) {
      final id = 'DEMO-$term-${scores.length + 1}';
      final info = CourseInfoJson();
      info.main.course = CourseMainJson(id: id, name: english ? en : zh, credits: '$credits');
      info.main.classroom = [ClassroomJson(name: room)];
      info.main.teacher = [
        TeacherJson(name: ['Alex Lin', 'Jamie Wu', 'Robin Chen'][scores.length % 3]),
      ];
      table.setCourseDetailByTimeString(day, periods, info);
      final days = [
        R.current.Monday,
        R.current.Tuesday,
        R.current.Wednesday,
        R.current.Thursday,
        R.current.Friday,
        R.current.Saturday,
      ];
      times[id] = '${days[day.index]} · ${periods.split('').join(' / ')}';
      scores.add(
        CourseScoreInfoJson(
          courseId: id,
          nameZh: zh,
          nameEn: en,
          credit: credits.toDouble(),
          category: credits == 3 ? '▲' : '☆',
          score: '$grade',
        ),
      );
    }

    if (term == 2) {
      add(Day.Monday, '234', 3, 'A302', '資料結構', 'Data Structures', 92);
      add(Day.Monday, '567', 3, 'B201', '線性代數', 'Linear Algebra', 85);
      add(Day.Tuesday, '123', 3, 'A401', '計算機組織', 'Computer Organization', 87);
      add(Day.Tuesday, '56', 2, 'C102', '設計思考', 'Design Thinking', 94);
      add(Day.Wednesday, '34', 1, 'B103', '英文會話', 'English Conversation', 91);
      add(Day.Wednesday, '567', 3, 'A302', '物件導向程式設計', 'Object-Oriented Programming', 89);
      add(Day.Thursday, '234', 3, 'C201', '離散數學', 'Discrete Mathematics', 84);
      add(Day.Thursday, '56', 1, 'Lab 2', '程式設計實習', 'Programming Lab', 96);
      add(Day.Thursday, '78', 0, 'Gym', '體育', 'Physical Education', 90);
      add(Day.Friday, '234', 3, 'B301', '資料庫系統', 'Database Systems', 93);
      add(Day.Friday, '56', 1, 'Lab 1', '數位實習', 'Digital Lab', 88);
      add(Day.Saturday, '12', 0, 'C101', '服務學習', 'Service Learning', 95);
    } else {
      add(Day.Monday, '123', 3, 'A201', '計算機概論', 'Intro to Computing', 88);
      add(Day.Monday, '56', 1, 'Lab 1', '計算機實習', 'Computer Lab', 93);
      add(Day.Tuesday, '234', 3, 'B101', '微積分', 'Calculus', 82);
      add(Day.Tuesday, '567', 3, 'A202', '普通物理', 'Physics', 80);
      add(Day.Wednesday, '12', 1, 'Lab 3', '物理實驗', 'Physics Lab', 95);
      add(Day.Wednesday, '34', 2, 'C101', '科技與社會', 'Technology and Society', 89);
      add(Day.Thursday, '234', 3, 'A302', '程式設計', 'Programming', 91);
      add(Day.Thursday, '567', 3, 'B302', '數位邏輯', 'Digital Logic', 87);
      add(Day.Friday, '12', 1, 'C202', '英文閱讀', 'English Reading', 89);
      add(Day.Friday, '34', 0, 'Gym', '體育', 'Physical Education', 91);
      add(Day.Friday, '567', 3, 'C201', '工程數學', 'Engineering Mathematics', 84);
      add(Day.Saturday, '12', 0, 'B102', '服務學習', 'Service Learning', 92);
    }
  }

  double get average =>
      scores.fold<double>(0, (sum, s) => sum + int.parse(s.score) * s.credit) / table.getTotalCredit();
}

/// CalendarPage can page indefinitely without fetching school events.
class DemoCalendar extends CalendarController {
  final DateTime today = DateTime.now();

  @override
  List<NTUTCalendarJson> getEventsFromDay(DateTime day) {
    final workshop = day.day == 1 || (day.day == today.day && day.month == today.month && day.year == today.year);
    if (!workshop && day.day != 15 && day.day != 25) return const [];
    final date = DateTime.utc(day.year, day.month, day.day, 2);
    return [
      NTUTCalendarJson.fromJson({
        'calStart': date.millisecondsSinceEpoch,
        'calEnd': date.add(const Duration(hours: 2)).millisecondsSinceEpoch,
        'calTitle': workshop ? R.current.demoWorkshop : R.current.demoExhibition,
        'calContent': workshop ? R.current.demoWorkshopInfo : R.current.demoExhibitionInfo,
        'creatorName': 'QAQ Demo',
      }),
    ];
  }

  @override
  Future<void> findFirstEventsFromToday({bool showLoadingDialog = true}) async {
    selectedEventsRx.value = getEventsFromDay(selectedDayRx.value);
  }

  @override
  Future<void> onPageChanged(DateTime focusedDay, {bool showLoadingDialog = true}) async {
    focusDayRx.value = focusedDay;
    selectedDayRx.value = DateTime.utc(focusedDay.year, focusedDay.month);
    selectedEventsRx.value = getEventsFromDay(selectedDayRx.value);
  }
}
