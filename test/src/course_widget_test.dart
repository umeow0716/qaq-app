import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:qaq_app/src/model/course/course_class_json.dart';
import 'package:qaq_app/src/model/coursetable/course_table_json.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/ui/pages/coursetable/course_table_control.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('widget groups adjacent periods by weekday, course and room', () async {
    await R.load(const Locale('en'));
    final table = CourseTableJson();
    void put(Day day, SectionNumber section, String room) {
      final info = CourseInfoJson();
      info.main.course = CourseMainJson(name: 'Demo', id: '100');
      info.main.classroom = [ClassroomJson(name: room)];
      table.setCourseDetailByTime(day, section, info);
    }

    put(Day.Monday, SectionNumber.T_1, 'A');
    put(Day.Monday, SectionNumber.T_2, 'A');
    put(Day.Monday, SectionNumber.T_3, 'B');
    put(Day.Monday, SectionNumber.T_5, 'B');
    put(Day.Sunday, SectionNumber.T_D, 'A');
    put(Day.UnKnown, SectionNumber.T_D, 'A');
    final controller = CourseTableControl()..set(table);
    final lessons = controller.widgetLessons();
    expect(lessons, hasLength(4));
    expect(lessons.first, {'day': 1, 'start': '08:10', 'end': '10:00', 'name': 'Demo', 'room': 'A'});
    expect(lessons.last['day'], 7);
    expect(lessons.last['end'], '22:00');
  });
}
