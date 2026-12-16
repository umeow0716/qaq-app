import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/route_manager.dart';
import 'package:qaq_app/src/demo/demo_data.dart';
import 'package:qaq_app/src/demo/demo_login.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/util/language_util.dart';
import 'package:qaq_app/ui/screen/demo_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    LanguageUtil.localeNotifier.value = const Locale('en');
    await R.load(const Locale('en'));
  });

  test('reserved demo username never falls through to portal sign-in', () {
    expect(DemoLogin.check(' QAQ-DEMO ', 'incorrect'), DemoLogin.rejected);
    expect(DemoLogin.check('normal-student', 'test-only'), DemoLogin.regular);
  });

  test('sample grades match classes and changes stay within one visit', () {
    for (final term in [1, 2]) {
      final data = DemoTerm(term);
      expect(data.table.getCourseIdList(), unorderedEquals(data.scores.map((item) => item.courseId)));
      expect(data.table.getTotalCredit(), 23);
      expect(data.average, inInclusiveRange(0, 100));
      data.completed['demo'] = {1};
      expect(DemoTerm(term).completed, isEmpty);
    }
  });

  test('calendar provides sample events on startup and when paging offline', () async {
    final calendar = DemoCalendar();
    await calendar.findFirstEventsFromToday();
    expect(calendar.selectedEventsRx, isNotEmpty);
    await calendar.onPageChanged(DateTime.utc(2027, 3));
    expect(calendar.selectedEventsRx.single.startTime.month, 3);
  });

  testWidgets('demo can inspect a course, switch semesters, view grades and exit', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DemoScreen())),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Data Structures').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(R.current.demoExercises));
    await tester.pumpAndSettle();
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, closeTo(2 / 3, .001));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('114-2').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('114-1').last);
    await tester.pumpAndSettle();
    expect(find.text('Calculus'), findsWidgets);
    await tester.tap(find.text(R.current.calendar));
    await tester.pumpAndSettle();
    expect(find.text(R.current.demoWorkshop), findsOneWidget);
    await tester.tap(find.text(R.current.titleScore));
    await tester.pumpAndSettle();
    expect(find.text(R.current.semesterGrades), findsOneWidget);
    await tester.tap(find.text(R.current.titleOther));
    await tester.pumpAndSettle();
    await tester.tap(find.text(R.current.demoExit));
    await tester.pumpAndSettle();
    expect(find.text('start'), findsOneWidget);
  });
}
