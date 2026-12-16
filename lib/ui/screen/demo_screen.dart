import 'package:eva_icons_flutter/eva_icons_flutter.dart';
import 'package:flutter/material.dart';
import 'package:qaq_app/src/demo/demo_data.dart';
import 'package:qaq_app/src/model/coursetable/course_table_json.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/ui/pages/calendar/calendar_page.dart';
import 'package:qaq_app/ui/pages/coursetable/course_table_page.dart';
import 'package:qaq_app/ui/pages/score/course_score_section.dart';
import 'package:qaq_app/ui/pages/score/rank_grade_metrics.dart';
import 'package:qaq_app/ui/pages/score/semester_score_grade_metrics.dart';

/// An isolated route, never a logged-in MainScreen or a campus session.
class DemoScreen extends StatefulWidget {
  const DemoScreen({super.key});

  @override
  State<DemoScreen> createState() => _DemoScreenState();
}

class _DemoScreenState extends State<DemoScreen> {
  final _terms = [DemoTerm(2), DemoTerm(1)];
  final _calendar = DemoCalendar();
  late DemoTerm _term = _terms.first;
  int _page = 0;

  void _details(CourseInfoJson info) {
    final id = info.main.course.id;
    final done = _term.completed.putIfAbsent(id, () => {0});
    final tasks = [R.current.demoOutline, R.current.demoExercises, R.current.demoProject];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(info.main.course.name, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text('${_term.times[id]} · ${info.main.getClassroomName()}'),
                Text(
                  '${R.current.instructor} · ${info.main.getTeacherName()}    ${R.current.credit} · ${info.main.course.credits}',
                ),
                const Divider(height: 28),
                Text(R.current.announcement, style: Theme.of(context).textTheme.titleMedium),
                Text(R.current.demoWorkshopInfo),
                const SizedBox(height: 16),
                LinearProgressIndicator(value: done.length / tasks.length),
                for (final (index, task) in tasks.indexed)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(task),
                    value: done.contains(index),
                    onChanged: (value) => update(() {
                      if (value == true) {
                        done.add(index);
                      } else {
                        done.remove(index);
                      }
                    }),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _grades() {
    final credits = _term.table.getTotalCredit().toString();
    return ListView(
      key: ValueKey(_term.label),
      padding: const EdgeInsets.all(16),
      children: [
        SemesterScoreGradeMetrics(
          totalAverageScoreValue: _term.average.toStringAsFixed(2),
          performanceScoreValue: '92',
          totalCreditValue: credits,
          creditsEarnedValue: credits,
        ),
        RankGradeMetrics(title: R.current.semesterRanking, rankInfo: _term.rank),
        CourseScoreSection(scoreInfoList: _term.scores),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = R.current;
    final labels = [r.titleCourse, r.calendar, r.titleScore, r.titleOther];
    const icons = [EvaIcons.clockOutline, EvaIcons.calendarOutline, EvaIcons.bookOpenOutline, EvaIcons.menu];
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: r.demoExit,
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('${labels[_page]} · Demo', style: Theme.of(context).textTheme.titleMedium),
        actions: [
          if (_page == 0 || _page == 2)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: DropdownButton<DemoTerm>(
                value: _term,
                underline: const SizedBox.shrink(),
                items: [for (final term in _terms) DropdownMenuItem(value: term, child: Text(term.label))],
                onChanged: (term) {
                  if (term != null) setState(() => _term = term);
                },
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: switch (_page) {
              0 => CourseTablePage.preview(key: ValueKey(_term.label), table: _term.table, onSelected: _details),
              1 => CalendarPage(controller: _calendar),
              2 => _grades(),
              _ => ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                    title: Text(r.demoStudent),
                    subtitle: Text(_term.table.studentId),
                  ),
                  const Divider(),
                  Text(r.demoMode, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(r.demoInfo),
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.logout),
                    label: Text(r.demoExit),
                  ),
                ],
              ),
            },
          ),
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _page,
        onTap: (page) => setState(() => _page = page),
        items: [for (final (i, label) in labels.indexed) BottomNavigationBarItem(icon: Icon(icons[i]), label: label)],
      ),
    );
  }
}
