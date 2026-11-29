import 'package:html/parser.dart' as html_parser;
import 'package:liblanis/liblanis.dart';

/// Identifies an openable timetable target in the teacher timetable view.
class TeacherTimetableTarget {
  final TeacherTimetableReference reference;
  final bool isOwn;
  final String? displayLabel;

  const TeacherTimetableTarget({
    required this.reference,
    this.isOwn = false,
    this.displayLabel,
  });

  TeacherTimetableCategory get category => reference.category;
  String get id => reference.id;
  String get label => displayLabel ?? reference.label;

  /// Stable key for caching and selection comparison.
  String get key => isOwn ? 'own' : '${reference.category.name}:${reference.id}';

  @override
  bool operator ==(Object other) =>
      other is TeacherTimetableTarget && key == other.key;

  @override
  int get hashCode => key.hashCode;
}

/// Selected cell entry inside a [TeacherTimetablePlan].
class TeacherEntrySelection {
  final int dayColumnIndex;
  final TeacherTimetableEntry entry;
  final TeacherTimetableEntry? pairedRegular;
  final List<TeacherTimetableEntry> additionalChanges;

  const TeacherEntrySelection({
    required this.dayColumnIndex,
    required this.entry,
    this.pairedRegular,
    this.additionalChanges = const [],
  });

  @override
  bool operator ==(Object other) =>
      other is TeacherEntrySelection &&
      dayColumnIndex == other.dayColumnIndex &&
      entry.id == other.entry.id;

  @override
  int get hashCode => Object.hash(dayColumnIndex, entry.id);
}

/// A timetable entry prepared for display in the grid or agenda list.
///
/// When a `substitutionChanged` entry uniquely matches a `regular` lesson on
/// the displayed day, the duplicate `regular` card is folded into
/// [pairedRegular] so only a single entry is rendered in the time slot.
class TeacherDisplayEntry {
  final TeacherTimetableEntry entry;
  final TeacherTimetableEntry? pairedRegular;
  final List<TeacherTimetableEntry> additionalChanges;

  const TeacherDisplayEntry({
    required this.entry,
    this.pairedRegular,
    this.additionalChanges = const [],
  });

  bool get isMergedCancellation =>
      entry.kind == TeacherTimetableEntryKind.substitutionChanged &&
      pairedRegular != null;
}

/// Returns `true` when [embeddedDate] (e.g. `"26.11.2026"`, `"26.11.26"`,
/// `"23.11."`) matches [displayedDay]. Returns `true` when [embeddedDate] is
/// null or empty (no date restriction). Returns `false` for unparseable dates.
bool matchesDisplayedDay(String? embeddedDate, DateTime displayedDay) {
  final raw = embeddedDate?.trim() ?? '';
  if (raw.isEmpty) return true;
  final match = RegExp(
    r'^(\d{1,2})\.(\d{1,2})\.(?:(\d{2}|\d{4}))?$',
  ).firstMatch(raw);
  if (match == null) return false;
  final day = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  if (day == null || month == null) return false;
  if (day != displayedDay.day || month != displayedDay.month) return false;
  final yearStr = match.group(3);
  if (yearStr == null) return true;
  final parsedYear = int.tryParse(yearStr);
  if (parsedYear == null) return false;
  final fullYear = yearStr.length == 2 ? 2000 + parsedYear : parsedYear;
  return fullYear == displayedDay.year;
}

/// Shortens a full German date (`"26.11.2026"` -> `"26.11."`) for narrow grid
/// eyebrows while leaving shorter or non-standard strings intact.
String compactEmbeddedDate(String raw) {
  final trimmed = raw.trim();
  final match = RegExp(r'^(\d{1,2}\.\d{1,2}\.)\d{2,4}$').firstMatch(trimmed);
  return match != null ? match.group(1)! : trimmed;
}

Set<String> _normalizedSet(Iterable<String> values) => {
  for (final v in values)
    if (v.trim().isNotEmpty) v.trim().toLowerCase(),
};

bool _hasIntersection(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return false;
  for (final item in a) {
    if (b.contains(item)) return true;
  }
  return false;
}

final _teacherCodePattern = RegExp(
  r'^[\p{L}\p{N}][\p{L}\p{N}_.-]*$',
  unicode: true,
);

Set<String> _knownTeacherCodes(List<String> teachers) {
  final codes = _normalizedSet(teachers);
  // Plain-text labels can include names or grouped teachers. Treat a list
  // containing those labels as unknown for a code-based conflict check.
  return codes.every(_teacherCodePattern.hasMatch) ? codes : const {};
}

/// Pairs `substitutionChanged` entries that apply to [displayedDay] with their
/// uniquely matching `regular` lesson in the same `(hourIndex, duration)` slot.
///
/// Paired `regular` entries are folded into [TeacherDisplayEntry.pairedRegular]
/// instead of rendering as a duplicate side-by-side card. Multiple changes
/// targeting the same `regular` lesson are grouped into
/// [TeacherDisplayEntry.additionalChanges]. Ambiguous matches, unequal spans,
/// and changes for other dates remain separate.
/// An unbadged change inherits [preferredWeekBadge] only when it has a date
/// that matches [displayedDay].
List<TeacherDisplayEntry> mergeTeacherDaySubstitutions(
  List<TeacherTimetableEntry> entries, {
  required DateTime displayedDay,
  String? preferredWeekBadge,
}) {
  final regularEntries = <TeacherTimetableEntry>[
    for (final e in entries)
      if (e.kind == TeacherTimetableEntryKind.regular) e,
  ];
  if (regularEntries.isEmpty) {
    return [for (final e in entries) TeacherDisplayEntry(entry: e)];
  }

  final planBadge = preferredWeekBadge?.trim().toLowerCase() ?? '';
  final changesByRegularId = <String, List<TeacherTimetableEntry>>{};
  final matchedChangeToRegular = <String, TeacherTimetableEntry>{};

  for (final sub in entries) {
    if (sub.kind != TeacherTimetableEntryKind.substitutionChanged) continue;
    final date = sub.embeddedDate?.trim() ?? '';
    if (!matchesDisplayedDay(date, displayedDay)) continue;

    final subSubject = sub.subject?.trim().toLowerCase() ?? '';
    final subRoom = sub.room?.trim().toLowerCase() ?? '';
    final subClasses = _normalizedSet(sub.classes);
    final subTeachers = _knownTeacherCodes(sub.teachers);
    final explicitBadge = sub.badge?.trim().toLowerCase() ?? '';
    final matchingBadge = explicitBadge.isNotEmpty
        ? explicitBadge
        : (date.isNotEmpty ? planBadge : '');

    var candidates = <TeacherTimetableEntry>[];
    for (final reg in regularEntries) {
      if (reg.hourIndex != sub.hourIndex || reg.duration != sub.duration) {
        continue;
      }
      final regClasses = _normalizedSet(reg.classes);
      final regTeachers = _knownTeacherCodes(reg.teachers);
      final regBadge = reg.badge?.trim().toLowerCase() ?? '';
      if ((subClasses.isNotEmpty &&
              regClasses.isNotEmpty &&
              !_hasIntersection(subClasses, regClasses)) ||
          (subTeachers.isNotEmpty &&
              regTeachers.isNotEmpty &&
              !_hasIntersection(subTeachers, regTeachers)) ||
          (matchingBadge.isNotEmpty &&
              regBadge.isNotEmpty &&
              matchingBadge != regBadge)) {
        continue;
      }
      final regSubject = reg.subject?.trim().toLowerCase() ?? '';
      if (subSubject.isNotEmpty && regSubject.isNotEmpty) {
        if (subSubject == regSubject) candidates.add(reg);
      } else {
        // Fallback when subject is missing: require class overlap or room match.
        final regRoom = reg.room?.trim().toLowerCase() ?? '';
        if (_hasIntersection(subClasses, regClasses) ||
            (subRoom.isNotEmpty && subRoom == regRoom)) {
          candidates.add(reg);
        }
      }
    }

    if (candidates.length > 1 && subClasses.isNotEmpty) {
      final byClass = [
        for (final reg in candidates)
          if (_hasIntersection(subClasses, _normalizedSet(reg.classes))) reg,
      ];
      if (byClass.isNotEmpty) candidates = byClass;
    }

    if (candidates.length > 1 && subRoom.isNotEmpty) {
      final byRoom = [
        for (final reg in candidates)
          if ((reg.room?.trim().toLowerCase() ?? '') == subRoom) reg,
      ];
      if (byRoom.isNotEmpty) candidates = byRoom;
    }

    if (candidates.length > 1 && matchingBadge.isNotEmpty) {
      final byBadge = [
        for (final reg in candidates)
          if (reg.badge?.trim().toLowerCase() == matchingBadge) reg,
      ];
      if (byBadge.isNotEmpty) candidates = byBadge;
    }

    if (candidates.length == 1) {
      final matched = candidates.single;
      changesByRegularId.putIfAbsent(matched.id, () => []).add(sub);
      matchedChangeToRegular[sub.id] = matched;
    }
  }

  if (changesByRegularId.isEmpty) {
    return [for (final e in entries) TeacherDisplayEntry(entry: e)];
  }

  final consumedChangeIds = <String>{};
  final result = <TeacherDisplayEntry>[];

  for (final e in entries) {
    if (e.kind == TeacherTimetableEntryKind.regular &&
        changesByRegularId.containsKey(e.id)) {
      // Replaced by its paired substitutionChanged entry below.
      continue;
    }
    if (consumedChangeIds.contains(e.id)) continue;

    final pairedRegular = matchedChangeToRegular[e.id];
    if (pairedRegular != null) {
      final group = changesByRegularId[pairedRegular.id]!;
      for (final c in group) {
        consumedChangeIds.add(c.id);
      }
      result.add(
        TeacherDisplayEntry(
          entry: group.first,
          pairedRegular: pairedRegular,
          additionalChanges: group.length > 1
              ? List.unmodifiable(group.sublist(1))
              : const [],
        ),
      );
      continue;
    }

    result.add(TeacherDisplayEntry(entry: e));
  }

  return result;
}

/// Match against the full day so the display filter cannot change which
/// lesson a substitution belongs to.
List<TeacherDisplayEntry> teacherDisplayEntriesForDay(
  List<TeacherTimetableEntry> entries, {
  required DateTime displayedDay,
  String? planWeekBadge,
  String? selectedBadge,
}) {
  final merged = mergeTeacherDaySubstitutions(
    entries,
    displayedDay: displayedDay,
    preferredWeekBadge: planWeekBadge,
  );
  final badge = selectedBadge?.trim() ?? '';
  if (badge.isEmpty) return merged;

  return [
    for (final display in merged)
      if (display.pairedRegular case final regular?)
        if (_isVisibleForBadge(regular, badge))
          display
        else ...[
          TeacherDisplayEntry(entry: display.entry),
          for (final change in display.additionalChanges)
            TeacherDisplayEntry(entry: change),
        ]
      else if (_isVisibleForBadge(display.entry, badge))
        display,
  ];
}

String? _readRawQueryParam(Uri uri, String key) {
  final rawQuery = uri.query;
  if (rawQuery.isEmpty) return null;
  for (final part in rawQuery.split('&')) {
    if (part.isEmpty) continue;
    final eq = part.indexOf('=');
    if (eq <= 0) continue;
    if (part.substring(0, eq) == key) {
      final rawVal = part.substring(eq + 1);
      String decoded;
      try {
        decoded = Uri.decodeQueryComponent(rawVal);
      } on FormatException {
        decoded = rawVal;
      }
      final trimmed = decoded.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
  }
  return null;
}

/// Safely reads the `e` (exemplar) query parameter without invoking
/// [Uri.queryParameters], which throws [FormatException] on non-UTF-8
/// percent-encoding emitted by SPH (e.g. `M%FCller`).
String? readTimetableExemplarParam(Uri uri) => _readRawQueryParam(uri, 'e');

/// Safely reads the `date` query parameter without invoking
/// [Uri.queryParameters].
String? readTimetableDateParam(Uri uri) => _readRawQueryParam(uri, 'date');

/// Builds the "My timetable" target for [overview].
///
/// Prefers the portal-provided [TeacherTimetableOverview.ownTimetableUrl] to
/// preserve existing cache keys, and falls back to `stundenplan.php?a=detail`
/// when SPH omits the button (e.g. for teachers without regular lessons).
TeacherTimetableTarget buildOwnTeacherTarget(
  TeacherTimetableOverview overview,
  String ownLabel,
) {
  final url =
      overview.ownTimetableUrl ??
      Uri.https('start.schulportal.hessen.de', '/stundenplan.php', const {
        'a': 'detail',
      });
  return TeacherTimetableTarget(
    isOwn: true,
    displayLabel: ownLabel,
    // Keep reference.label locale-independent so cached own plans stay
    // reachable across app language changes.
    reference: TeacherTimetableReference(
      category: TeacherTimetableCategory.teacher,
      id: '',
      label: '',
      url: url,
    ),
  );
}

/// Returns `true` if [raw] looks like a valid teacher Kürzel (non-empty,
/// single token without whitespace or control characters).
bool isValidCustomTeacherCode(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > 40) return false;
  return !RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(trimmed);
}

/// Returns `true` when [id] is a reliable teacher Kürzel (not a multi-word
/// page title fallback from `parsePlanDocument`).
bool isReliableTeacherCode(String? id) {
  if (id == null) return false;
  final trimmed = id.trim();
  return trimmed.isNotEmpty && !RegExp(r'\s').hasMatch(trimmed);
}

/// Builds a deterministic [TeacherTimetableTarget] for a teacher Kürzel that
/// may not appear in [overview.teachers] (e.g. a substitute teacher).
TeacherTimetableTarget buildCustomTeacherTarget(
  String code,
  TeacherTimetableOverview overview,
) {
  final trimmed = code.trim();
  String? exemplar;
  String? date;

  final contextUrls = <Uri>[
    for (final ref in overview.teachers) ref.url,
    if (overview.ownTimetableUrl != null) overview.ownTimetableUrl!,
    for (final ref in overview.classes) ref.url,
    for (final ref in overview.rooms) ref.url,
    for (final ref in overview.breakSupervisions) ref.url,
  ];
  for (final uri in contextUrls) {
    exemplar ??= readTimetableExemplarParam(uri);
    date ??= readTimetableDateParam(uri);
    if (exemplar != null && date != null) break;
  }

  final params = <String, String>{
    'a': 'detail',
    'e': ?exemplar,
    't': trimmed,
    'date': ?date,
  };
  final url = Uri.https(
    'start.schulportal.hessen.de',
    '/stundenplan.php',
    params,
  );
  return TeacherTimetableTarget(
    reference: TeacherTimetableReference(
      category: TeacherTimetableCategory.teacher,
      id: trimmed,
      label: trimmed,
      url: url,
    ),
  );
}

enum TeacherGridRowKind { lesson, pause }

/// Display row in the teacher timetable grid (either a lesson period or a
/// synthesized slim break bar that also carries break supervisions).
class TeacherGridRow {
  final TeacherGridRowKind kind;
  final TimeTableRow? lessonRow;

  /// For [TeacherGridRowKind.pause]: the 1-based [TimeTableRow.index] of the
  /// lesson row that immediately follows this break.
  final int? beforeHourIndex;

  /// Optional start/end times for break rows (for TimeMarker positioning).
  final SphTimeOfDay? startTime;
  final SphTimeOfDay? endTime;

  const TeacherGridRow.lesson(TimeTableRow row)
    : kind = TeacherGridRowKind.lesson,
      lessonRow = row,
      beforeHourIndex = null,
      startTime = null,
      endTime = null;

  const TeacherGridRow.pause({
    required this.beforeHourIndex,
    this.startTime,
    this.endTime,
  }) : kind = TeacherGridRowKind.pause,
       lessonRow = null;

  SphTimeOfDay? get effectiveStartTime =>
      kind == TeacherGridRowKind.lesson ? lessonRow!.startTime : startTime;

  SphTimeOfDay? get effectiveEndTime =>
      kind == TeacherGridRowKind.lesson ? lessonRow!.endTime : endTime;
}

/// Builds the ordered grid rows for [plan], inserting slim break rows wherever
/// there is a time gap between periods or a [TeacherTimetableEntryKind.breakSupervision]
/// attached to a period.
List<TeacherGridRow> buildTeacherGridRows(TeacherTimetablePlan plan) {
  final pauseBeforeIndices = <int>{};
  for (final day in plan.days) {
    for (final entry in day) {
      if (entry.isBreakSupervision && entry.hourIndex != null) {
        pauseBeforeIndices.add(entry.hourIndex!);
      }
    }
  }

  final rows = <TeacherGridRow>[];
  TimeTableRow? prev;
  for (final row in plan.hours) {
    final gapMinutes =
        !plan.timesHidden &&
            prev != null &&
            _hasRealTime(prev.endTime) &&
            _hasRealTime(row.startTime)
        ? prev.endTime.differenceInMinutes(row.startTime)
        : 0;
    final hasTimeGap = gapMinutes > 10;
    final hasSupervisionBefore = pauseBeforeIndices.contains(row.lessonIndex);
    if (hasTimeGap || hasSupervisionBefore) {
      rows.add(
        TeacherGridRow.pause(
          beforeHourIndex: row.lessonIndex,
          startTime: hasTimeGap ? prev!.endTime : null,
          endTime: hasTimeGap ? row.startTime : null,
        ),
      );
    }
    rows.add(TeacherGridRow.lesson(row));
    prev = row;
  }
  return rows;
}

bool _hasRealTime(SphTimeOfDay t) => t.hour != 0 || t.minute != 0;

/// Zero-redundancy cell presentation for a [TeacherTimetableEntry].
class TeacherCellPresentation {
  final String? eyebrow;
  final String title;
  final String subtitle;

  const TeacherCellPresentation({
    this.eyebrow,
    required this.title,
    required this.subtitle,
  });
}

/// Formats a timetable entry for the grid without repeating the active view's
/// own dimension (no teacher code on teacher plan, no class on class plan,
/// no room on room plan, no location on break-supervision plan).
TeacherCellPresentation formatTeacherCell(
  TeacherTimetableEntry entry,
  TeacherTimetableCategory viewCategory, {
  required String fallbackLesson,
  required String fallbackBooking,
  required String fallbackSubstitution,
  String? fallbackSubstitutionChanged,
  String Function(String badge)? weekBadgeLabel,
  bool compactDate = false,
}) {
  if (entry.isBreakSupervision) {
    final main = viewCategory == TeacherTimetableCategory.breakSupervision
        ? (entry.teachers.isNotEmpty
              ? entry.teachers.join(', ')
              : (entry.supervisionLocation ?? ''))
        : (entry.supervisionLocation ??
              (entry.teachers.isNotEmpty ? entry.teachers.join(', ') : ''));
    return TeacherCellPresentation(eyebrow: null, title: main, subtitle: '');
  }

  if (entry.isRoomBooking) {
    final rawDate = entry.embeddedDate?.trim();
    final date = (rawDate != null && rawDate.isNotEmpty)
        ? (compactDate ? compactEmbeddedDate(rawDate) : rawDate)
        : null;
    final eyebrow = (date != null && date.isNotEmpty) ? 'R&M $date' : 'R&M';
    final main = viewCategory == TeacherTimetableCategory.room
        ? (entry.teachers.isNotEmpty
              ? entry.teachers.join(', ')
              : (entry.subject ?? fallbackBooking))
        : (entry.room ?? entry.subject ?? fallbackBooking);
    final subParts = <String>[];
    if (entry.subject != null &&
        entry.subject!.trim().isNotEmpty &&
        entry.subject != main) {
      subParts.add(entry.subject!.trim());
    }
    if (viewCategory != TeacherTimetableCategory.teacher &&
        entry.teachers.isNotEmpty &&
        main != entry.teachers.join(', ')) {
      subParts.add(entry.teachers.join(', '));
    }
    return TeacherCellPresentation(
      eyebrow: eyebrow,
      title: main,
      subtitle: subParts.join(' · '),
    );
  }

  if (entry.isEmbeddedSubstitution) {
    final rawDate = entry.embeddedDate?.trim();
    final date = (rawDate != null && rawDate.isNotEmpty)
        ? (compactDate ? compactEmbeddedDate(rawDate) : rawDate)
        : null;
    final isAdded = entry.kind == TeacherTimetableEntryKind.substitutionAdded;
    final eyebrow = (date != null && date.isNotEmpty)
        ? (isAdded ? '+$date' : '−$date')
        : (isAdded ? '+' : '−');
    final subParts = <String>[];
    if (viewCategory != TeacherTimetableCategory.schoolClass &&
        entry.classes.isNotEmpty) {
      subParts.add(entry.classes.join(', '));
    }
    if (viewCategory != TeacherTimetableCategory.room &&
        entry.room != null &&
        entry.room!.trim().isNotEmpty) {
      subParts.add(entry.room!.trim());
    }
    if (viewCategory != TeacherTimetableCategory.teacher &&
        entry.teachers.isNotEmpty) {
      subParts.add(entry.teachers.join(', '));
    }
    return TeacherCellPresentation(
      eyebrow: eyebrow,
      title: (entry.subject?.trim().isNotEmpty ?? false)
          ? entry.subject!.trim()
          : (isAdded
                ? fallbackSubstitution
                : (fallbackSubstitutionChanged ?? fallbackSubstitution)),
      subtitle: subParts.join(' · '),
    );
  }

  final subParts = <String>[];
  if (viewCategory != TeacherTimetableCategory.schoolClass &&
      entry.classes.isNotEmpty) {
    subParts.add(entry.classes.join(', '));
  }
  if (viewCategory != TeacherTimetableCategory.teacher &&
      entry.teachers.isNotEmpty) {
    subParts.add(entry.teachers.join(', '));
  }
  if (viewCategory != TeacherTimetableCategory.room &&
      entry.room != null &&
      entry.room!.trim().isNotEmpty) {
    subParts.add(entry.room!.trim());
  }
  final badge = entry.badge?.trim();
  final eyebrow = (badge != null && badge.isNotEmpty)
      ? (weekBadgeLabel != null ? weekBadgeLabel(badge) : badge)
      : null;

  return TeacherCellPresentation(
    eyebrow: eyebrow,
    title: (entry.subject?.trim().isNotEmpty ?? false)
        ? entry.subject!.trim()
        : fallbackLesson,
    subtitle: subParts.join(' · '),
  );
}

/// Cross-link target discovered from an entry's metadata (class, room, teacher,
/// or break supervision location) matched against available catalog references.
class TeacherCrossLink {
  final TeacherTimetableCategory category;
  final String displayLabel;
  final TeacherTimetableTarget target;

  const TeacherCrossLink({
    required this.category,
    required this.displayLabel,
    required this.target,
  });
}

/// Non-linkable attribute row (e.g. course code, or a class/room/teacher that
/// is not present in the school's navigable catalog).
class TeacherStaticAttribute {
  final TeacherTimetableCategory? category;
  final String text;
  final bool isCourse;

  const TeacherStaticAttribute({
    this.category,
    required this.text,
    this.isCourse = false,
  });
}

/// Splits an entry's metadata into zero-redundancy interactive [TeacherCrossLink]s
/// and non-linkable [TeacherStaticAttribute]s.
({List<TeacherCrossLink> links, List<TeacherStaticAttribute> attributes})
resolveEntryMetadata({
  required TeacherTimetableEntry entry,
  TeacherTimetableEntry? pairedRegular,
  required TeacherTimetablePlan plan,
  required TeacherTimetableOverview overview,
  required String openRoomPlanLabel,
}) {
  final links = <TeacherCrossLink>[];
  final attributes = <TeacherStaticAttribute>[];
  final seenKeys = <String>{};
  final seenAttrs = <String>{};

  void addAttribute(TeacherStaticAttribute attr) {
    final attrKey =
        '${attr.category?.name ?? ''}|${attr.isCourse}|${attr.text.trim().toLowerCase()}';
    if (seenAttrs.add(attrKey)) {
      attributes.add(attr);
    }
  }

  TeacherTimetableReference? findRef(
    TeacherTimetableCategory category,
    String query,
  ) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final list = switch (category) {
      TeacherTimetableCategory.teacher => overview.teachers,
      TeacherTimetableCategory.schoolClass => overview.classes,
      TeacherTimetableCategory.room => overview.rooms,
      TeacherTimetableCategory.breakSupervision => overview.breakSupervisions,
    };
    for (final ref in list) {
      if (ref.id.trim().toLowerCase() == normalized ||
          ref.label.trim().toLowerCase() == normalized) {
        return ref;
      }
    }
    if (plan.category == category) {
      for (final ref in plan.availableTargets) {
        if (ref.id.trim().toLowerCase() == normalized ||
            ref.label.trim().toLowerCase() == normalized) {
          return ref;
        }
      }
    }
    return null;
  }

  void addLink(
    TeacherTimetableCategory category,
    String displayLabel,
    TeacherTimetableReference ref,
  ) {
    final target = TeacherTimetableTarget(reference: ref);
    if (seenKeys.add(target.key)) {
      links.add(
        TeacherCrossLink(
          category: category,
          displayLabel: displayLabel,
          target: target,
        ),
      );
    }
  }

  void collectFrom(TeacherTimetableEntry source) {
    if (plan.category != TeacherTimetableCategory.schoolClass) {
      for (final cls in source.classes) {
        final ref = findRef(TeacherTimetableCategory.schoolClass, cls);
        if (ref != null) {
          addLink(TeacherTimetableCategory.schoolClass, cls, ref);
        } else if (cls.trim().isNotEmpty) {
          addAttribute(
            TeacherStaticAttribute(
              category: TeacherTimetableCategory.schoolClass,
              text: cls.trim(),
            ),
          );
        }
      }
    }

    if (plan.category != TeacherTimetableCategory.room &&
        source.room != null &&
        source.room!.trim().isNotEmpty) {
      final roomName = source.room!.trim();
      final ref = findRef(TeacherTimetableCategory.room, roomName);
      if (ref != null) {
        addLink(
          TeacherTimetableCategory.room,
          source.isRoomBooking ? openRoomPlanLabel : roomName,
          ref,
        );
      } else {
        addAttribute(
          TeacherStaticAttribute(
            category: TeacherTimetableCategory.room,
            text: roomName,
          ),
        );
      }
    }

    if (plan.category != TeacherTimetableCategory.teacher) {
      for (final teacher in source.teachers) {
        final ref = findRef(TeacherTimetableCategory.teacher, teacher);
        if (ref != null) {
          addLink(TeacherTimetableCategory.teacher, ref.label, ref);
        } else if (teacher.trim().isNotEmpty) {
          addAttribute(
            TeacherStaticAttribute(
              category: TeacherTimetableCategory.teacher,
              text: teacher.trim(),
            ),
          );
        }
      }
    }

    if (plan.category != TeacherTimetableCategory.breakSupervision &&
        source.supervisionLocation != null &&
        source.supervisionLocation!.trim().isNotEmpty) {
      final loc = source.supervisionLocation!.trim();
      final ref = findRef(TeacherTimetableCategory.breakSupervision, loc);
      if (ref != null) {
        addLink(TeacherTimetableCategory.breakSupervision, loc, ref);
      } else if (!source.isBreakSupervision) {
        addAttribute(
          TeacherStaticAttribute(
            category: TeacherTimetableCategory.breakSupervision,
            text: loc,
          ),
        );
      }
    }

    if (source.course != null && source.course!.trim().isNotEmpty) {
      final courseText = source.course!.trim();
      final subjectText = source.subject?.trim().toLowerCase() ?? '';
      if (courseText.toLowerCase() != subjectText) {
        addAttribute(TeacherStaticAttribute(text: courseText, isCourse: true));
      }
    }
  }

  collectFrom(entry);
  if (pairedRegular != null) {
    collectFrom(pairedRegular);
  }

  return (links: links, attributes: attributes);
}

/// Returns `true` when [tooltip] is merely Lanis's auto-generated summary
/// (`"<Fach> im Raum <Raum> bei der Klasse/Stufe/Lerngruppe <Klasse>"`)
/// that duplicates structured fields already displayed in the card/inspector.
bool isRedundantLanisTooltip(String? tooltip) {
  if (tooltip == null) return true;
  final trimmed = tooltip.trim();
  if (trimmed.isEmpty) return true;
  if (trimmed.contains(' bei der Klasse/Stufe/Lerngruppe ')) return true;
  // Standard Lanis teacher-plan boilerplate: "<Fach> im Raum <Raum> (<Kurs>)"
  return RegExp(
    r'^[^.\n!?]+ im Raum [^.\n!?]+(\s*\([^)]+\))?$',
  ).hasMatch(trimmed);
}

/// Strips HTML tags cleanly for inline notice banners.
String plainNoticeText(String noticeHtml) {
  final doc = html_parser.parseFragment(noticeHtml);
  for (final el in doc.querySelectorAll('a, button')) {
    el.remove();
  }
  return (doc.text ?? '')
      .replaceAll('\u00A0', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Filters [entries] by an optional school-week badge (e.g. "A", "B").
/// Break supervisions, substitutions, and room bookings always remain visible.
List<TeacherTimetableEntry> filterTeacherDayByBadge(
  List<TeacherTimetableEntry> entries,
  String? selectedBadge,
) {
  final badge = selectedBadge?.trim() ?? '';
  if (badge.isEmpty) return entries;
  return [
    for (final entry in entries)
      if (_isVisibleForBadge(entry, badge)) entry,
  ];
}

bool _isVisibleForBadge(TeacherTimetableEntry entry, String badge) =>
    entry.isBreakSupervision ||
    entry.isEmbeddedSubstitution ||
    entry.isRoomBooking ||
    (entry.badge?.trim().isEmpty ?? true) ||
    entry.badge?.trim() == badge;

/// Collects all distinct week badges present in [plan].
List<String> collectTeacherWeekBadges(TeacherTimetablePlan plan) {
  final set = <String>{
    if (plan.weekBadge != null && plan.weekBadge!.trim().isNotEmpty)
      plan.weekBadge!.trim(),
    for (final day in plan.days)
      for (final e in day)
        if (e.badge != null && e.badge!.trim().isNotEmpty) e.badge!.trim(),
  };
  return set.toList()..sort();
}
