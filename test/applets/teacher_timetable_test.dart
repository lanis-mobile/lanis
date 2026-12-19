import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lanis/applets/timetable/teacher/teacher_timetable_grid.dart';
import 'package:lanis/applets/timetable/teacher/teacher_timetable_models.dart';
import 'package:lanis/applets/timetable/teacher/teacher_timetable_panels.dart';
import 'package:lanis/applets/timetable/teacher/teacher_timetable_view.dart';
import 'package:lanis/applets/timetable/timetable_version_button.dart';
import 'package:lanis/features/offline/cache_context.dart';
import 'package:lanis/generated/l10n.dart';
import 'package:liblanis/liblanis.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

Widget _wrap(Widget child, {Size? size, double textScale = 1.0}) {
  return MaterialApp(
    locale: const Locale('de'),
    localizationsDelegates: testLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(
        size: size ?? const Size(800, 900),
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(body: child),
    ),
  );
}

TimeTableRow _hour(int idx, int sh, int sm, int eh, int em) => TimeTableRow(
  TimeTableRowType.lesson,
  SphTimeOfDay(hour: sh, minute: sm),
  SphTimeOfDay(hour: eh, minute: em),
  '$idx',
  idx,
);

TeacherTimetableEntry _entry({
  required String id,
  TeacherTimetableEntryKind kind = TeacherTimetableEntryKind.regular,
  String? subject = 'Mathe',
  String? course,
  String? room = 'R102',
  List<String> classes = const ['5a'],
  List<String> teachers = const ['CAP'],
  String? supervisionLocation,
  String? badge,
  String? embeddedDate,
  int duration = 1,
  int hourIndex = 1,
}) => TeacherTimetableEntry(
  id: id,
  kind: kind,
  subject: subject,
  course: course,
  room: room,
  classes: classes,
  teachers: teachers,
  supervisionLocation: supervisionLocation,
  badge: badge,
  embeddedDate: embeddedDate,
  duration: duration,
  startTime: const SphTimeOfDay(hour: 8, minute: 0),
  endTime: const SphTimeOfDay(hour: 8, minute: 45),
  hourIndex: hourIndex,
);

void main() {
  group('teacher_timetable_models', () {
    test('buildTeacherGridRows skips <=10min passing gaps and keeps real breaks & supervisions', () {
      final plan = TeacherTimetablePlan(
        category: TeacherTimetableCategory.teacher,
        targetId: 'CAP',
        title: 'CAP',
        weekdayIndices: const [0],
        hours: [
          _hour(1, 8, 0, 8, 45),
          // 5-minute passing period -> no pause row
          _hour(2, 8, 50, 9, 35),
          // 20-minute real break -> pause row
          _hour(3, 9, 55, 10, 40),
          // 0-minute gap, but has break supervision before hour 4 -> pause row
          _hour(4, 10, 40, 11, 25),
        ],
        days: [
          [
            _entry(
              id: 'sup4',
              kind: TeacherTimetableEntryKind.breakSupervision,
              subject: null,
              supervisionLocation: 'Hof',
              hourIndex: 4,
            ),
          ],
        ],
      );

      final rows = buildTeacherGridRows(plan);
      final kinds = rows.map((r) => r.kind).toList();
      expect(kinds, [
        TeacherGridRowKind.lesson,
        TeacherGridRowKind.lesson,
        TeacherGridRowKind.pause,
        TeacherGridRowKind.lesson,
        TeacherGridRowKind.pause,
        TeacherGridRowKind.lesson,
      ]);
    });

    test('filterTeacherDayByBadge keeps break supervisions, substitutions, and room bookings', () {
      final entries = [
        _entry(id: 'a', badge: 'A'),
        _entry(id: 'b', badge: 'B'),
        _entry(
          id: 'sub',
          kind: TeacherTimetableEntryKind.substitutionAdded,
          badge: 'B',
        ),
        _entry(
          id: 'rm',
          kind: TeacherTimetableEntryKind.roomBooking,
          badge: 'B',
        ),
        _entry(
          id: 'sup',
          kind: TeacherTimetableEntryKind.breakSupervision,
          supervisionLocation: 'Hof',
          badge: 'B',
        ),
      ];

      final filtered = filterTeacherDayByBadge(entries, 'A');
      expect(filtered.map((e) => e.id), ['a', 'sub', 'rm', 'sup']);
    });

    test('isRedundantLanisTooltip hides boilerplate but preserves real notes mentioning a room', () {
      expect(isRedundantLanisTooltip(null), isTrue);
      expect(isRedundantLanisTooltip('Mathe im Raum R102 (5a-M)'), isTrue);
      expect(
        isRedundantLanisTooltip('Mathe bei der Klasse/Stufe/Lerngruppe 5a'),
        isTrue,
      );
      expect(
        isRedundantLanisTooltip('Klausur entfällt. Bitte im Raum R102 melden!'),
        isFalse,
      );
    });
  });

  group('TeacherTimetableGrid & TeacherPlanCatalogPanel widgets', () {
    testWidgets('places overlapping multi-period lessons in side-by-side lanes without overflow at 1.4x text scale', (tester) async {
      final plan = TeacherTimetablePlan(
        category: TeacherTimetableCategory.teacher,
        targetId: 'CAP',
        title: 'CAP',
        weekdayIndices: const [0, 1],
        hours: [
          _hour(1, 8, 0, 8, 45),
          _hour(2, 8, 45, 9, 30),
        ],
        days: [
          [
            _entry(id: 'double', subject: 'Mathe', hourIndex: 1, duration: 2),
            _entry(
              id: 'overlap',
              kind: TeacherTimetableEntryKind.substitutionAdded,
              subject: 'Vertretung',
              hourIndex: 2,
              duration: 1,
            ),
          ],
          const [],
        ],
      );

      await tester.pumpWidget(
        _wrap(
          TeacherTimetableGrid(
            plan: plan,
            weekStart: DateTime(2026, 11, 23),
            onSelectEntry: (_, _) {},
          ),
          textScale: 1.4,
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final mathRect = tester.getRect(find.text('Mathe'));
      final subRect = tester.getRect(find.text('Vertretung'));
      // Overlapping entries must be placed in distinct horizontal lanes.
      expect(mathRect.right <= subRect.left || subRect.right <= mathRect.left, isTrue);
    });

    testWidgets('single-day view handles mismatched weekdayIndices length safely', (tester) async {
      final plan = TeacherTimetablePlan(
        category: TeacherTimetableCategory.room,
        targetId: 'R102',
        title: 'R102',
        weekdayIndices: const [0],
        hours: [_hour(1, 8, 0, 8, 45)],
        days: [
          [_entry(id: 'd1', subject: 'Bio')],
          [_entry(id: 'd2', subject: 'Chemie')],
        ],
      );

      await tester.pumpWidget(
        _wrap(
          TeacherTimetableGrid(
            plan: plan,
            weekStart: DateTime(2026, 11, 23),
            singleDay: true,
            onSelectEntry: (_, _) {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(Tab), findsNWidgets(2));
    });

    testWidgets('TeacherPlanCatalogPanel filters safely with Unicode characters and renders non-teacher chip wrap', (tester) async {
      final overview = TeacherTimetableOverview(
        teachers: [
          TeacherTimetableReference(
            category: TeacherTimetableCategory.teacher,
            id: 'CAP',
            label: 'Istanbul, Ali (CAP)',
            url: Uri.parse('https://start.schulportal.hessen.de/stundenplan.php?a=detail&t=CAP'),
          ),
        ],
        classes: [
          TeacherTimetableReference(
            category: TeacherTimetableCategory.schoolClass,
            id: '4b',
            label: '4b',
            url: Uri.parse('https://start.schulportal.hessen.de/stundenplan.php?a=detail_klasse&k=4b'),
          ),
        ],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: true,
      );

      await tester.pumpWidget(
        _wrap(
          TeacherPlanCatalogPanel(
            overview: overview,
            ownTarget: null,
            activeTarget: null,
            expandedCategories: const {
              TeacherTimetableCategory.teacher,
              TeacherTimetableCategory.schoolClass,
            },
            onToggleCategory: (_) {},
            onSelectTarget: (_) {},
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'İstanbul');
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('4b'), findsNothing);
    });

    testWidgets('no overflow at 320px/1.5x in single-day strip, agenda eyebrow, KW+weekBadge header, context banner, and inspector', (tester) async {
      final longBadge = 'VeryLongBadgeTextThatWouldOverflowNarrowContainers';
      final plan = TeacherTimetablePlan(
        category: TeacherTimetableCategory.teacher,
        targetId: 'CAP',
        title: 'CAP',
        weekBadge: 'A',
        noticeHtml: '<p>Hinweis</p>',
        validFromLabel: 'ab 23.11.2026 ' * 10,
        weekdayIndices: const [0, 1, 2, 3, 4],
        hours: [_hour(1, 8, 0, 8, 45)],
        days: [
          [
            _entry(id: 'e1', subject: 'Mathe', badge: longBadge),
            _entry(id: 'e2', subject: 'Physik', badge: longBadge),
          ],
          const [],
          const [],
          const [],
          const [],
        ],
      );
      final overview = TeacherTimetableOverview(
        teachers: const [],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: false,
      );

      // 1. Single-day view (tabs + agenda eyebrow) at 320px, 1.5x text scale
      await tester.pumpWidget(
        _wrap(
          TeacherTimetableGrid(
            plan: plan,
            weekStart: DateTime(2026, 11, 23),
            singleDay: true,
            compact: true,
            onSelectEntry: (_, _) {},
          ),
          size: const Size(320, 640),
          textScale: 1.5,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 2. Week view KW + weekBadge header at 1280px, 1.5x text scale
      await tester.pumpWidget(
        _wrap(
          TeacherTimetableGrid(
            plan: plan,
            weekStart: DateTime(2026, 11, 23),
            selectedBadge: 'A',
            onSelectEntry: (_, _) {},
          ),
          size: const Size(1280, 800),
          textScale: 1.5,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 3. Context banner with very long validFromLabel
      await tester.pumpWidget(
        _wrap(
          TeacherPlanContextBanner(plan: plan),
          size: const Size(320, 200),
          textScale: 1.5,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 4. Inspector with negative dayColumnIndex & long hero/sibling eyebrow
      await tester.pumpWidget(
        _wrap(
          TeacherEntryInspectorPanel(
            plan: plan,
            overview: overview,
            selection: TeacherEntrySelection(
              dayColumnIndex: -1,
              entry: plan.days[0].first,
            ),
            weekStart: DateTime(2026, 11, 23),
            onOpenTarget: (_) {},
            onSelectSibling: (_) {},
            onClose: () {},
          ),
          size: const Size(252, 700),
          textScale: 1.5,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        _wrap(
          TeacherEntryInspectorPanel(
            plan: plan,
            overview: overview,
            selection: TeacherEntrySelection(
              dayColumnIndex: 0,
              entry: plan.days[0].first,
            ),
            weekStart: DateTime(2026, 11, 23),
            onOpenTarget: (_) {},
            onSelectSibling: (_) {},
            onClose: () {},
          ),
          size: const Size(252, 700),
          textScale: 1.5,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    test('mergeTeacherDaySubstitutions pairs matching cancellation and preserves additions and metadata', () {
      final regularSport = _entry(
        id: 'reg-sport',
        subject: 'Sport',
        course: '1-Sp-LK',
        room: 'Sporthalle 1',
        classes: const ['1'],
        duration: 2,
        hourIndex: 1,
      );
      final addedMathe = _entry(
        id: 'add-mathe',
        kind: TeacherTimetableEntryKind.substitutionAdded,
        subject: 'Mathe',
        room: 'R102',
        classes: const ['1'],
        embeddedDate: '26.11.2026',
        duration: 1,
        hourIndex: 1,
      );
      final changedSport = _entry(
        id: 'chg-sport',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        subject: 'Sport',
        room: 'Sporthalle 1',
        classes: const ['1', '2'],
        embeddedDate: '26.11.2026',
        duration: 2,
        hourIndex: 1,
      );

      final merged = mergeTeacherDaySubstitutions(
        [regularSport, addedMathe, changedSport],
        displayedDay: DateTime(2026, 11, 26),
      );
      expect(merged.map((d) => d.entry.id).toList(), ['add-mathe', 'chg-sport']);
      expect(merged[1].pairedRegular?.id, 'reg-sport');
      expect(merged[1].isMergedCancellation, isTrue);

      // Different displayed day keeps both regular and substitutionChanged separate.
      final otherDay = mergeTeacherDaySubstitutions(
        [regularSport, changedSport],
        displayedDay: DateTime(2026, 12, 3),
      );
      expect(otherDay.map((d) => d.entry.id).toList(), ['reg-sport', 'chg-sport']);
      expect(otherDay[1].pairedRegular, isNull);

      // Metadata resolution merges course from pairedRegular without duplicating class/room.
      final overview = TeacherTimetableOverview(
        teachers: const [],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: false,
      );
      final plan = TeacherTimetablePlan(
        category: TeacherTimetableCategory.teacher,
        targetId: 'CAP2',
        title: 'CAP2',
        weekdayIndices: const [0],
        hours: [_hour(1, 8, 0, 9, 0)],
        days: [
          [regularSport, changedSport],
        ],
      );
      final meta = resolveEntryMetadata(
        entry: changedSport,
        pairedRegular: regularSport,
        plan: plan,
        overview: overview,
        openRoomPlanLabel: 'Raumplan öffnen',
      );
      expect(
        meta.attributes.where((a) => a.isCourse).map((a) => a.text),
        ['1-Sp-LK'],
      );
    });

    test('mergeTeacherDaySubstitutions keeps unequal spans and ambiguous A/B slots separate, groups multiple changes', () {
      // Unequal duration stays separate
      final regDouble = _entry(id: 'reg-2h', subject: 'E', duration: 2, hourIndex: 1);
      final chgSingle = _entry(
        id: 'chg-1h',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        subject: 'E',
        embeddedDate: '23.11.',
        duration: 1,
        hourIndex: 1,
      );
      final unequal = mergeTeacherDaySubstitutions(
        [regDouble, chgSingle],
        displayedDay: DateTime(2026, 11, 23),
      );
      expect(unequal.length, 2);

      // Ambiguous A/B week without preferredWeekBadge stays separate; with preferredWeekBadge narrows
      final regA = _entry(id: 'reg-a', subject: 'E', badge: 'A', hourIndex: 1);
      final regB = _entry(id: 'reg-b', subject: 'E', badge: 'B', hourIndex: 1);
      final chgE = _entry(
        id: 'chg-e',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        subject: 'E',
        embeddedDate: '23.11.2026',
        hourIndex: 1,
      );
      final ambiguous = mergeTeacherDaySubstitutions(
        [regA, regB, chgE],
        displayedDay: DateTime(2026, 11, 23),
      );
      expect(ambiguous.length, 3);

      final narrowed = mergeTeacherDaySubstitutions(
        [regA, regB, chgE],
        displayedDay: DateTime(2026, 11, 23),
        preferredWeekBadge: 'A',
      );
      expect(narrowed.map((d) => d.entry.id).toList(), ['reg-b', 'chg-e']);
      expect(narrowed[1].pairedRegular?.id, 'reg-a');

      // Multiple changes targeting the same lesson are grouped into additionalChanges
      final chgE2 = _entry(
        id: 'chg-e-2',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        subject: 'E',
        embeddedDate: '23.11.2026',
        hourIndex: 1,
      );
      final grouped = mergeTeacherDaySubstitutions(
        [regA, chgE, chgE2],
        displayedDay: DateTime(2026, 11, 23),
      );
      expect(grouped.length, 1);
      expect(grouped.single.entry.id, 'chg-e');
      expect(grouped.single.pairedRegular?.id, 'reg-a');
      expect(grouped.single.additionalChanges.map((e) => e.id), ['chg-e-2']);
    });

    test('matchesDisplayedDay, compactEmbeddedDate, and target URL helpers handle edge cases safely', () {
      expect(matchesDisplayedDay('23.11.2026', DateTime(2026, 11, 23)), isTrue);
      expect(matchesDisplayedDay('23.11.26', DateTime(2026, 11, 23)), isTrue);
      expect(matchesDisplayedDay('01.01.', DateTime(2027, 1, 1)), isTrue);
      expect(matchesDisplayedDay('24.11.2026', DateTime(2026, 11, 23)), isFalse);
      expect(matchesDisplayedDay('invalid', DateTime(2026, 11, 23)), isFalse);
      expect(compactEmbeddedDate('26.11.2026'), '26.11.');
      expect(compactEmbeddedDate('26.11.'), '26.11.');

      // Non-UTF-8 Latin-1 percent-encoding in catalog URL must not throw FormatException.
      final overview = TeacherTimetableOverview(
        ownTimetableUrl: null,
        teachers: [
          TeacherTimetableReference(
            category: TeacherTimetableCategory.teacher,
            id: 'MÜL',
            label: 'Müller (MÜL)',
            url: Uri.parse(
              'https://start.schulportal.hessen.de/stundenplan.php?a=detail&e=2&t=M%FCller&date=2026-11-23',
            ),
          ),
        ],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: true,
      );

      final own = buildOwnTeacherTarget(overview, 'Mein Plan');
      expect(own.isOwn, isTrue);
      expect(
        own.reference.url.toString(),
        'https://start.schulportal.hessen.de/stundenplan.php?a=detail',
      );

      final custom = buildCustomTeacherTarget('Vtr&date=hack', overview);
      expect(custom.id, 'Vtr&date=hack');
      expect(custom.reference.url.queryParameters['a'], 'detail');
      expect(custom.reference.url.queryParameters['e'], '2');
      expect(custom.reference.url.queryParameters['t'], 'Vtr&date=hack');
      expect(custom.reference.url.queryParameters['date'], '2026-11-23');

      expect(isValidCustomTeacherCode('VTR'), isTrue);
      expect(isValidCustomTeacherCode('Max Mustermann'), isFalse);
      expect(isValidCustomTeacherCode('   '), isFalse);
      expect(isReliableTeacherCode('CAP2'), isTrue);
      expect(isReliableTeacherCode('Max Mustermann'), isFalse);
    });

    testWidgets('cancelled double lesson renders once with strikethrough in week grid, day agenda, and hides paired regular in inspector siblings', (tester) async {
      final regularE = _entry(
        id: 'reg-e',
        subject: 'E',
        course: 'E-LK-1',
        room: 'R201',
        classes: const ['Q1'],
        duration: 2,
        hourIndex: 1,
      );
      final changedE = _entry(
        id: 'chg-e',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        subject: 'E',
        room: 'R201',
        classes: const ['Q1'],
        embeddedDate: '23.11.2026',
        duration: 2,
        hourIndex: 1,
      );
      final plan = TeacherTimetablePlan(
        category: TeacherTimetableCategory.teacher,
        targetId: 'KOP',
        title: 'KOP',
        weekdayIndices: const [0],
        hours: [_hour(1, 7, 55, 8, 40), _hour(2, 8, 45, 9, 30)],
        days: [
          [regularE, changedE],
        ],
      );
      final overview = TeacherTimetableOverview(
        teachers: const [],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: false,
      );

      // 1. Week grid: only 1 'E' tile, struck through, compact date '−23.11.'
      await tester.pumpWidget(
        _wrap(
          TeacherTimetableGrid(
            plan: plan,
            weekStart: DateTime(2026, 11, 23),
            compact: true,
            onSelectEntry: (_, _) {},
          ),
          size: const Size(390, 700),
        ),
      );
      await tester.pump();
      expect(find.text('E'), findsOneWidget);
      expect(find.text('−23.11.'), findsOneWidget);
      final weekTitle = tester.widget<Text>(find.text('E'));
      expect(weekTitle.style?.decoration, TextDecoration.lineThrough);

      // 2. Single-day agenda: only 1 'E' card, struck through, full date '−23.11.2026'
      await tester.pumpWidget(
        _wrap(
          TeacherTimetableGrid(
            plan: plan,
            weekStart: DateTime(2026, 11, 23),
            singleDay: true,
            compact: true,
            onSelectEntry: (_, _) {},
          ),
          size: const Size(390, 700),
        ),
      );
      await tester.pump();
      expect(find.text('E'), findsOneWidget);
      expect(find.text('−23.11.2026'), findsOneWidget);
      final dayTitle = tester.widget<Text>(find.text('E'));
      expect(dayTitle.style?.decoration, TextDecoration.lineThrough);

      // 3. Inspector: shows course from pairedRegular and omits pairedRegular from siblings
      await tester.pumpWidget(
        _wrap(
          TeacherEntryInspectorPanel(
            plan: plan,
            overview: overview,
            selection: TeacherEntrySelection(
              dayColumnIndex: 0,
              entry: changedE,
            ),
            weekStart: DateTime(2026, 11, 23),
            onOpenTarget: (_) {},
            onSelectSibling: (_) {},
          ),
          size: const Size(360, 700),
        ),
      );
      await tester.pump();
      expect(find.text('E-LK-1'), findsOneWidget);
      expect(find.text('Parallel in dieser Stunde'), findsNothing);
    });

    test(
      'switching the week filter cannot move a cancellation to another class',
      () {
        final regularA = _entry(id: 'regular-a', badge: 'A', classes: ['8A']);
        final regularB = _entry(id: 'regular-b', badge: 'B', classes: ['8B']);
        final cancellation = _entry(
          id: 'cancellation-a',
          kind: TeacherTimetableEntryKind.substitutionChanged,
          classes: ['8A'],
          embeddedDate: '23.11.2026',
        );
        final day = DateTime(2026, 11, 23);

        final weekA = teacherDisplayEntriesForDay(
          [regularA, regularB, cancellation],
          displayedDay: day,
          selectedBadge: 'A',
        );
        expect(weekA.single.pairedRegular, same(regularA));

        final weekB = teacherDisplayEntriesForDay(
          [regularA, regularB, cancellation],
          displayedDay: day,
          selectedBadge: 'B',
        );
        expect(weekB.map((entry) => entry.entry), [regularB, cancellation]);
        expect(weekB.last.pairedRegular, isNull);

        final sameClassA = _entry(
          id: 'same-class-a',
          badge: 'A',
          classes: ['8B'],
        );
        final ambiguousCancellation = _entry(
          id: 'ambiguous-cancellation',
          kind: TeacherTimetableEntryKind.substitutionChanged,
          classes: ['8B'],
        );
        final ambiguous = teacherDisplayEntriesForDay(
          [sameClassA, regularB, ambiguousCancellation],
          displayedDay: day,
          selectedBadge: 'B',
        );
        expect(ambiguous.map((entry) => entry.entry), [
          regularB,
          ambiguousCancellation,
        ]);

        final disjoint = mergeTeacherDaySubstitutions([
          regularB,
          cancellation,
        ], displayedDay: day);
        expect(disjoint.map((entry) => entry.entry), [regularB, cancellation]);

        final conflictingBadge = _entry(
          id: 'different-week',
          kind: TeacherTimetableEntryKind.substitutionChanged,
          classes: ['8B'],
          badge: 'A',
        );
        final differentWeeks = mergeTeacherDaySubstitutions([
          regularB,
          conflictingBadge,
        ], displayedDay: day);
        expect(differentWeeks.map((entry) => entry.entry), [
          regularB,
          conflictingBadge,
        ]);
      },
    );

    test('cancellation only merges with a compatible known teacher', () {
      final regular = _entry(id: 'regular', teachers: ['ABC']);
      final day = DateTime(2026, 11, 23);
      TeacherTimetableEntry cancellation(List<String> teachers) => _entry(
        id: 'cancellation',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        teachers: teachers,
        embeddedDate: '23.11.2026',
      );

      final differentTeacher = cancellation(['XYZ']);
      final separate = teacherDisplayEntriesForDay([
        regular,
        differentTeacher,
      ], displayedDay: day);
      expect(separate.map((entry) => entry.entry), [regular, differentTeacher]);

      for (final teachers in [
        [' abc ', 'XYZ'],
        ['Example Teacher'],
        <String>[],
      ]) {
        final change = cancellation(teachers);
        final paired = teacherDisplayEntriesForDay([
          regular,
          change,
        ], displayedDay: day);
        expect(paired.single.entry, same(change));
        expect(paired.single.pairedRegular, same(regular));
      }
    });

    test('dated cancellation cannot consume a different week in All weeks', () {
      final regularB = _entry(id: 'regular-b', badge: 'B');
      final day = DateTime(2026, 11, 23);
      final cancellation = _entry(
        id: 'cancellation',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        embeddedDate: '23.11.2026',
      );
      final separate = teacherDisplayEntriesForDay(
        [regularB, cancellation],
        displayedDay: day,
        planWeekBadge: ' A ',
      );
      expect(separate.map((entry) => entry.entry), [regularB, cancellation]);

      final explicitB = _entry(
        id: 'explicit-b',
        kind: TeacherTimetableEntryKind.substitutionChanged,
        embeddedDate: '23.11.2026',
        badge: 'B',
      );
      final weekly = _entry(id: 'every-week');
      for (final (regular, change) in [
        (regularB, explicitB),
        (weekly, cancellation),
      ]) {
        final paired = teacherDisplayEntriesForDay(
          [regular, change],
          displayedDay: day,
          planWeekBadge: 'A',
        );
        expect(paired.single.entry, same(change));
        expect(paired.single.pairedRegular, same(regular));
      }
    });

    testWidgets('catalog panel offers direct Kürzel lookup for unlisted teachers and hides it for exact matches or restricted accounts', (tester) async {
      final overview = TeacherTimetableOverview(
        teachers: [
          TeacherTimetableReference(
            category: TeacherTimetableCategory.teacher,
            id: 'CAP',
            label: 'Caputo (CAP)',
            url: Uri.parse(
              'https://start.schulportal.hessen.de/stundenplan.php?a=detail&e=1&t=CAP&date=2026-11-23',
            ),
          ),
        ],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: true,
      );

      TeacherTimetableTarget? selected;
      await tester.pumpWidget(
        _wrap(
          TeacherPlanCatalogPanel(
            overview: overview,
            ownTarget: buildOwnTeacherTarget(overview, 'Mein Plan'),
            ownTeacherId: 'KOP',
            activeTarget: null,
            expandedCategories: const {TeacherTimetableCategory.teacher},
            onToggleCategory: (_) {},
            onSelectTarget: (t) => selected = t,
          ),
        ),
      );
      await tester.pump();

      // Unlisted teacher code bypasses "Keine Treffer" and opens direct target
      await tester.enterText(find.byType(TextField), 'VTR');
      await tester.pump();
      expect(find.text('Keine Treffer'), findsNothing);
      final directFinder = find.text('Lehrkraft „VTR“ direkt öffnen');
      expect(directFinder, findsOneWidget);
      await tester.tap(directFinder);
      await tester.pump();
      expect(selected?.id, 'VTR');
      expect(selected?.reference.url.queryParameters['t'], 'VTR');
      expect(selected?.reference.url.queryParameters['e'], '1');
      expect(selected?.reference.url.queryParameters['date'], '2026-11-23');

      // Exact catalog match (case-insensitive) suppresses direct lookup
      await tester.enterText(find.byType(TextField), 'cap');
      await tester.pump();
      expect(find.text('Lehrkraft „cap“ direkt öffnen'), findsNothing);

      // Own teacher ID suppresses direct lookup
      await tester.enterText(find.byType(TextField), 'kop');
      await tester.pump();
      expect(find.text('Lehrkraft „kop“ direkt öffnen'), findsNothing);

      // Query with whitespace suppresses direct lookup
      await tester.enterText(find.byType(TextField), 'Max Muster');
      await tester.pump();
      expect(find.text('Keine Treffer'), findsOneWidget);

      final restricted = TeacherTimetableOverview(
        teachers: const [],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: false,
      );
      await tester.pumpWidget(
        _wrap(
          TeacherPlanCatalogPanel(
            overview: restricted,
            ownTarget: buildOwnTeacherTarget(restricted, 'Mein Plan'),
            activeTarget: null,
            expandedCategories: const {},
            onToggleCategory: (_) {},
            onSelectTarget: (_) {},
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'VTR');
      await tester.pump();
      expect(directFinder, findsNothing);
    });

    testWidgets(
      'offline startup opens the first cached plan and direct lookup follows its version',
      (tester) async {
        tester.view.physicalSize = const Size(1500, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(LanisClient.reset);
        final scope = ProviderContainer(overrides: testLanisOverrides());
        addTearDown(scope.dispose);
        final id = await addTestAccount(
          scope,
          accountType: AccountType.teacher,
        );
        await scope.read(activeAccountProvider.notifier).select(id);
        final cache = scope.read(cacheServiceProvider);
        final offline = OfflineCacheContext(
          account: AccountSummary(
            localId: id,
            schoolID: 1,
            schoolName: 'School',
            username: 'teacher',
            accountType: AccountType.teacher,
            creationDate: DateTime(2026, 11, 1),
          ),
          config: scope.read(lanisConfigProvider),
          cache: cache,
          settings: scope.read(accountSpecificSettingsProvider)!,
        );
        const versions = [
          TimetableVersion(date: '2026-11-23', label: 'Current plan'),
          TimetableVersion(date: '2026-12-11', label: 'Future plan'),
        ];
        TeacherTimetableReference teacher(String code) =>
            TeacherTimetableReference(
              category: TeacherTimetableCategory.teacher,
              id: code,
              label: code,
              url: Uri.https(
                'start.schulportal.hessen.de',
                '/stundenplan.php',
                {'a': 'detail', 't': code, 'date': versions.first.date},
              ),
            );
        final cachedTeacher = teacher('CACHE');
        final overview = TeacherTimetableOverview(
          teachers: [teacher('MISS'), cachedTeacher],
          classes: const [],
          rooms: const [],
          breakSupervisions: const [],
          canViewOtherTeachers: true,
        );
        await cache.execute(
          accountId: id,
          request: TimetableTeacherParserCacheRequests.getHome(),
          load: () async => overview,
        );
        Future<void> cachePlan(
          TeacherTimetableReference reference,
          String date,
        ) => cache.execute(
          accountId: id,
          request: TimetableTeacherParserCacheRequests.getTimetable(reference),
          load: () async => TeacherTimetablePlan(
            category: TeacherTimetableCategory.teacher,
            targetId: reference.id,
            title: reference.label,
            planDate: date,
            availableVersions: versions,
            weekdayIndices: const [0],
            hours: [_hour(1, 8, 0, 8, 45)],
            days: [const []],
          ),
        );
        await cachePlan(cachedTeacher, versions.first.date);
        await cachePlan(
          cachedTeacher.withDate(versions.last.date),
          versions.last.date,
        );
        final direct = buildCustomTeacherTarget('VTR', overview);
        await cachePlan(direct.reference, versions.first.date);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scope,
            child: _wrap(
              TeacherTimetableView(offline: offline),
              size: const Size(1500, 1000),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final catalog = find.byType(TeacherPlanCatalogPanel);
        expect(
          tester.widget<TeacherPlanCatalogPanel>(catalog).activeTarget?.id,
          'CACHE',
        );
        final searchField = find.descendant(
          of: catalog,
          matching: find.byType(TextField),
        );
        await tester.enterText(searchField, 'VTR');
        await tester.pumpAndSettle();
        final directRow = find.ancestor(
          of: find.text('Lehrkraft „VTR“ direkt öffnen'),
          matching: find.byType(InkWell),
        );
        expect(tester.widget<InkWell>(directRow).onTap, isNotNull);

        final picker = find.byType(TimetableVersionButton);
        expect(
          tester
              .widget<TimetableVersionButton>(picker)
              .isVersionEnabled
              ?.call(versions.last),
          isTrue,
        );
        await tester.tap(find.text('Current plan'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, 'Future plan'));
        await tester.pumpAndSettle();

        expect(
          tester.widget<TimetableVersionButton>(picker).selectedDate,
          versions.last.date,
        );
        expect(tester.widget<TextField>(searchField).controller?.text, 'VTR');
        expect(tester.widget<InkWell>(directRow).onTap, isNull);
      },
    );

    testWidgets('TeacherTimetableView defaults to own plan via a=detail when overview.ownTimetableUrl is null, and falls back on non-network error', (tester) async {
      final requestedUrls = <String>[];
      var failOwn = false;

      final overview = TeacherTimetableOverview(
        ownTimetableUrl: null,
        teachers: [
          TeacherTimetableReference(
            category: TeacherTimetableCategory.teacher,
            id: 'AAA',
            label: 'Acker (AAA)',
            url: Uri.parse(
              'https://start.schulportal.hessen.de/stundenplan.php?a=detail&e=1&t=AAA&date=2026-11-23',
            ),
          ),
        ],
        classes: const [],
        rooms: const [],
        breakSupervisions: const [],
        canViewOtherTeachers: true,
      );

      Future<void> pumpView() async {
        late _FakeTeacherParser parser;
        final scope = ProviderContainer(
          overrides: [
            ...testLanisOverrides(),
            sessionProvider.overrideWith(_FakeTeacherSessionNotifier.new),
            timetableTeacherParserProvider.overrideWith((ref) => parser),
          ],
        );
        addTearDown(() {
          scope.dispose();
          LanisClient.reset();
        });
        final id = await addTestAccount(scope, accountType: AccountType.teacher);
        await scope.read(activeAccountProvider.notifier).select(id);
        parser = _FakeTeacherParser(
          scope.read(appletContextProvider),
          overview: overview,
          onGetTimetable: (ref) async {
            requestedUrls.add(ref.url.toString());
            if (ref.url.queryParameters['t'] == null && failOwn) {
              throw UnknownException('Missing teacher timetable plan (.plan)');
            }
            final targetId = ref.url.queryParameters['t'] ?? 'KOP';
            return TeacherTimetablePlan(
              category: TeacherTimetableCategory.teacher,
              targetId: targetId,
              title: targetId,
              weekdayIndices: const [0],
              hours: [_hour(1, 8, 0, 8, 45)],
              days: [const []],
            );
          },
        );
        addTearDown(parser.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scope,
            child: _wrap(TeacherTimetableView(key: ValueKey(failOwn))),
          ),
        );
        await tester.pumpAndSettle();
      }

      // 1. Teacher without regular timetable still opens own plan first (a=detail)
      await pumpView();
      expect(requestedUrls, [
        'https://start.schulportal.hessen.de/stundenplan.php?a=detail',
      ]);

      // 2. If a=detail fails with UnknownException (pure admin), falls back to first catalog teacher
      requestedUrls.clear();
      failOwn = true;
      await pumpView();
      expect(requestedUrls, [
        'https://start.schulportal.hessen.de/stundenplan.php?a=detail',
        'https://start.schulportal.hessen.de/stundenplan.php?a=detail',
        'https://start.schulportal.hessen.de/stundenplan.php?a=detail&e=1&t=AAA&date=2026-11-23',
      ]);
    });
  });
}

class _FakeTeacherSession implements LanisSession {
  @override
  AccountType get accountTypeOrNull => AccountType.teacher;
  @override
  int get authGeneration => 0;
  @override
  Future<void> reauthenticateIfStale(int observedGeneration) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTeacherSessionNotifier extends Session {
  @override
  LanisSession build() => _FakeTeacherSession();
}

class _FakeTeacherParser extends TimetableTeacherParser {
  final TeacherTimetableOverview overview;
  final Future<TeacherTimetablePlan> Function(TeacherTimetableReference ref)
  onGetTimetable;

  _FakeTeacherParser(
    super.context, {
    required this.overview,
    required this.onGetTimetable,
  }) : super(isConnected: () async => true);

  @override
  Future<TeacherTimetableOverview> getHome() async => overview;

  @override
  Future<TeacherTimetablePlan> getTimetable(
    TeacherTimetableReference reference,
  ) => onGetTimetable(reference);
}
