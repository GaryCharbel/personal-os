import '../models/enums.dart';
import '../models/parsed_capture.dart';
import '../models/recurrence_rule.dart';

/// A known project the parser can match by name ("Finish Acme landing page").
class ProjectHint {
  const ProjectHint({
    required this.id,
    required this.name,
    required this.environment,
  });
  final String id;
  final String name;
  final LifeEnvironment environment;
}

/// Offline natural-language interpreter for quick capture.
///
/// Recognises dates ("tomorrow", "next friday", "dec 15", "15/12"), times
/// ("3 PM", "15:30", "noon", "tonight"), relative offsets ("in 2 hours"),
/// recurrence ("every weekday", "every 2 weeks"), durations ("for 45 min"),
/// priorities ("!!", "p1", "urgent"), tags ("#design"), environments
/// ("#work", or inferred from keywords / matched projects) and intent
/// ("remind me to …", "note: …", "meeting …").
///
/// Numeric dates are read day-first (15/12) unless [monthFirst] is set.
class CaptureParser {
  CaptureParser({
    this.projects = const [],
    this.monthFirst = false,
    this.defaultEnvironment,
  });

  final List<ProjectHint> projects;
  final bool monthFirst;
  final LifeEnvironment? defaultEnvironment;

  // dart format off
  static const _months = {
    'jan': 1, 'january': 1, 'feb': 2, 'february': 2, 'mar': 3, 'march': 3,
    'apr': 4, 'april': 4, 'may': 5, 'jun': 6, 'june': 6, 'jul': 7,
    'july': 7, 'aug': 8, 'august': 8, 'sep': 9, 'sept': 9, 'september': 9,
    'oct': 10, 'october': 10, 'nov': 11, 'november': 11, 'dec': 12,
    'december': 12,
  };
  // dart format on

  // dart format off
  static const _weekdays = {
    'monday': 1, 'mon': 1, 'tuesday': 2, 'tue': 2, 'tues': 2,
    'wednesday': 3, 'wed': 3, 'thursday': 4, 'thu': 4, 'thur': 4,
    'thurs': 4, 'friday': 5, 'fri': 5, 'saturday': 6, 'sat': 6,
    'sunday': 7, 'sun': 7,
  };
  // dart format on

  // dart format off
  static const _workWords = [
    'meeting', 'client', 'clients', 'sales', 'invoice', 'deploy', 'release',
    'landing page', 'pr', 'pull request', 'bug', 'standup', 'stand-up',
    'sprint', 'proposal', 'demo', 'presentation', 'backend', 'frontend',
    'api', 'server', 'customer', 'customers', 'office', 'contract', 'quote',
    'pos', 'deadline', 'review', 'code', 'feature', 'boss', 'team',
    'follow up', 'follow-up', 'email', 'report',
  ];
  // dart format on

  // dart format off
  static const _personalWords = [
    'gym', 'boxing', 'workout', 'run', 'running', 'groceries', 'grocery',
    'shopping', 'family', 'mom', 'dad', 'mum', 'brother', 'sister',
    'doctor', 'dentist', 'haircut', 'barber', 'read', 'reading', 'book',
    'learn', 'learning', 'course', 'birthday', 'dinner', 'lunch',
    'laundry', 'clean', 'cleaning', 'rent', 'savings', 'budget',
    'errand', 'errands', 'pharmacy', 'car', 'friends', 'movie',
  ];
  // dart format on

  // dart format off
  static const _eventWords = [
    'meeting', 'call with', 'appointment', 'interview', 'lunch with',
    'dinner with', 'standup', 'stand-up', 'session', 'class', 'party',
    'flight', 'wedding', 'conference', 'webinar',
  ];
  // dart format on

  ParsedCapture parse(String input, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    final s = _Scanner(input);
    final recognised = <String>[];

    // ---------------------------------------------------------------- intent
    var kind = CaptureKind.task;
    if (s.take(RegExp(r'^\s*(note|n)\s*:\s*')) != null) {
      kind = CaptureKind.note;
    } else if (s.take(RegExp(r'^\s*(event|e)\s*:\s*')) != null) {
      kind = CaptureKind.event;
    } else if (s.take(RegExp(r'^\s*(reminder|r)\s*:\s*')) != null ||
        s.take(RegExp(r'^\s*remind\s+me\s+(to\s+|about\s+|that\s+)?')) !=
            null) {
      kind = CaptureKind.reminder;
    } else if (s.take(RegExp(r'^\s*(task|t|todo)\s*:\s*')) != null) {
      kind = CaptureKind.task;
    }

    if (kind == CaptureKind.note) {
      // Notes keep their text verbatim apart from tags.
      final tags = _takeTags(s, recognised, note: true);
      final text = s.remainingKeepingLines();
      return ParsedCapture(
        raw: input,
        title: text,
        kind: kind,
        // (from what the note says, not from its tags' names)
        environment: tags.env ?? _inferEnvironment(text, null),
        tags: tags.tags,
        recognised: recognised,
      );
    }

    // ------------------------------------------------------------ recurrence
    RecurrenceRule? recurrence;
    DateTime? date;
    final rec = _takeRecurrence(s, today);
    if (rec != null) {
      recurrence = rec.rule;
      date = rec.firstDate;
      recognised.add(rec.label);
    }

    // -------------------------------------------------------------- duration
    int? duration;
    final dur = s.take(
      RegExp(
        r'\bfor\s+(\d+(?:\.\d+)?|an?|half\s+an?)\s*(hours?|hrs?|h|minutes?|mins?|m)\b',
      ),
    );
    if (dur != null) {
      final amount = _amount(dur.group(1)!);
      final unit = dur.group(2)!;
      duration = unit.startsWith('h') ? (amount * 60).round() : amount.round();
      recognised.add('${_fmtDuration(duration)} long');
    }

    // ------------------------------------------------------ relative offsets
    int? minuteOfDay;
    final rel = s.take(
      RegExp(
        r'\bin\s+(\d+(?:\.\d+)?|an?|half\s+an?)\s*(minutes?|mins?|m|hours?|hrs?|h|days?|d|weeks?|w)\b',
      ),
    );
    if (rel != null && date == null) {
      final amount = _amount(rel.group(1)!);
      final unit = rel.group(2)!;
      if (unit.startsWith('m') || unit.startsWith('h')) {
        final minutes = unit.startsWith('h')
            ? (amount * 60).round()
            : amount.round();
        final at = clock.add(Duration(minutes: minutes));
        date = DateTime(at.year, at.month, at.day);
        minuteOfDay = at.hour * 60 + at.minute;
        recognised.add('in ${_fmtDuration(minutes)}');
      } else {
        final days = unit.startsWith('w')
            ? (amount * 7).round()
            : amount.round();
        date = _addDays(today, days);
        recognised.add('in $days day${days == 1 ? '' : 's'}');
      }
    }

    // ------------------------------------------------------------------ date
    if (date == null) {
      final d = _takeDate(s, today);
      if (d != null) {
        date = d.date;
        recognised.add(d.label);
        minuteOfDay ??= d.impliedMinute;
      }
    }

    // ------------------------------------------------------------------ time
    if (minuteOfDay == null || recognised.contains('tonight')) {
      final t = _takeTime(s);
      if (t != null) {
        minuteOfDay = t;
        recognised.add(_fmtTime(t));
      }
    }

    // A bare time that already passed today means tomorrow.
    if (date == null && minuteOfDay != null && recurrence == null) {
      final candidate = today.add(Duration(minutes: minuteOfDay));
      date = candidate.isAfter(clock) ? today : _addDays(today, 1);
    }

    // -------------------------------------------------------------- priority
    final priority = _takePriority(s, recognised);

    // ----------------------------------------------------------- tags / env
    final tags = _takeTags(s, recognised);

    // ------------------------------------------------------------- project
    ProjectHint? project;
    final lowerRemaining = s.remaining().toLowerCase();
    for (final p in [
      ...projects,
    ]..sort((a, b) => b.name.length.compareTo(a.name.length))) {
      final name = p.name.toLowerCase().trim();
      if (name.isEmpty) continue;
      if (RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(lowerRemaining)) {
        project = p;
        recognised.add('project ${p.name}');
        break;
      }
    }

    final title = _cleanTitle(s.remaining());
    final lowerTitle = title.toLowerCase();

    // An explicit "meeting at 3" style line becomes an event.
    if (kind == CaptureKind.task &&
        minuteOfDay != null &&
        _eventWords.any((w) => _containsWord(lowerTitle, w))) {
      kind = CaptureKind.event;
    }

    final environment =
        tags.env ??
        project?.environment ??
        _inferEnvironment(lowerTitle, null) ??
        defaultEnvironment;

    return ParsedCapture(
      raw: input,
      title: title.isEmpty ? input.trim() : title,
      untitled: title.isEmpty,
      kind: kind,
      date: date,
      minuteOfDay: minuteOfDay,
      environment: environment,
      priority: priority,
      recurrence: recurrence,
      durationMinutes: duration,
      projectId: project?.id,
      tags: tags.tags,
      recognised: recognised,
    );
  }

  // ------------------------------------------------------------------------

  _RecurrenceMatch? _takeRecurrence(_Scanner s, DateTime today) {
    // every weekday / every day / daily
    if (s.take(RegExp(r'\b(every\s+weekday|on\s+weekdays|weekdays)\b')) !=
        null) {
      return _RecurrenceMatch(
        RecurrenceRule.weekdaysOnly,
        _nextMatching(today, const [1, 2, 3, 4, 5], inclusive: true),
        'every weekday',
      );
    }
    final everyN = s.take(
      RegExp(r'\bevery\s+(\d+|other)\s+(days?|weeks?|months?|years?)\b'),
    );
    if (everyN != null) {
      final n = everyN.group(1) == 'other' ? 2 : int.parse(everyN.group(1)!);
      final freq = _freq(everyN.group(2)!);
      return _RecurrenceMatch(
        RecurrenceRule(frequency: freq, interval: n),
        today,
        'every $n ${everyN.group(2)}',
      );
    }
    final dayNames = _weekdays.keys.join('|');
    final everyDays = s.take(
      RegExp(
        '\\bevery\\s+((?:$dayNames)(?:\\s*(?:,|and|&)\\s*(?:$dayNames))*)\\b',
      ),
    );
    if (everyDays != null) {
      final days =
          RegExp(dayNames)
              .allMatches(everyDays.group(1)!)
              .map((m) => _weekdays[m.group(0)!]!)
              .toSet()
              .toList()
            ..sort();
      return _RecurrenceMatch(
        RecurrenceRule(frequency: RecurrenceFrequency.weekly, weekdays: days),
        _nextMatching(today, days, inclusive: true),
        'every ${everyDays.group(1)}',
      );
    }
    final simple = s.take(
      RegExp(
        r'\b(every\s+(day|week|month|year)|daily|weekly|monthly|yearly)\b',
      ),
    );
    if (simple != null) {
      final word = simple.group(2) ?? simple.group(1)!;
      return _RecurrenceMatch(
        RecurrenceRule(frequency: _freq(word)),
        today,
        simple.group(0)!,
      );
    }
    return null;
  }

  RecurrenceFrequency _freq(String word) {
    if (word.startsWith('day') || word == 'daily') {
      return RecurrenceFrequency.daily;
    }
    if (word.startsWith('week')) return RecurrenceFrequency.weekly;
    if (word.startsWith('month')) return RecurrenceFrequency.monthly;
    return RecurrenceFrequency.yearly;
  }

  _DateMatch? _takeDate(_Scanner s, DateTime today) {
    const prep = r'(?:(?:on|by|due|before)\s+)?';

    if (s.take(RegExp('\\b$prep(day\\s+after\\s+tomorrow)\\b')) != null) {
      return _DateMatch(_addDays(today, 2), 'day after tomorrow');
    }
    if (s.take(RegExp('\\b$prep(tomorrow|tmrw|tmr|tom)\\b')) != null) {
      return _DateMatch(_addDays(today, 1), 'tomorrow');
    }
    if (s.take(RegExp(r'\btonight\b')) != null) {
      return _DateMatch(today, 'tonight', impliedMinute: 20 * 60);
    }
    if (s.take(RegExp('\\b$prep(today)\\b')) != null) {
      return _DateMatch(today, 'today');
    }
    if (s.take(RegExp(r'\b(this\s+weekend|weekend)\b')) != null) {
      return _DateMatch(
        _nextMatching(today, const [6], inclusive: true),
        'this weekend',
      );
    }
    if (s.take(RegExp('\\b$prep(next\\s+week)\\b')) != null) {
      return _DateMatch(
        _nextMatching(today, const [1], inclusive: false),
        'next week',
      );
    }
    if (s.take(RegExp('\\b$prep(next\\s+month)\\b')) != null) {
      return _DateMatch(DateTime(today.year, today.month + 1), 'next month');
    }
    if (s.take(RegExp('\\b$prep(end\\s+of\\s+(?:the\\s+)?month)\\b')) != null) {
      return _DateMatch(
        DateTime(today.year, today.month + 1, 0),
        'end of month',
      );
    }

    final dayNames = _weekdays.keys.join('|');
    final wd = s.take(RegExp('\\b$prep(?:(next|this)\\s+)?($dayNames)\\b'));
    if (wd != null) {
      final target = _weekdays[wd.group(2)!]!;
      var date = _nextMatching(today, [
        target,
      ], inclusive: wd.group(1) == 'this');
      if (wd.group(1) == 'next' && _sameIsoWeek(date, today)) {
        date = _addDays(date, 7);
      }
      return _DateMatch(date, '${wd.group(1) ?? ''} ${wd.group(2)}'.trim());
    }

    // 2026-12-15
    final iso = s.take(RegExp('\\b$prep(\\d{4})-(\\d{1,2})-(\\d{1,2})\\b'));
    if (iso != null) {
      final d = _safeDate(
        int.parse(iso.group(1)!),
        int.parse(iso.group(2)!),
        int.parse(iso.group(3)!),
      );
      if (d != null) return _DateMatch(d, _fmtDate(d));
    }

    final monthNames = _months.keys.join('|');
    // dec 15 / december 15th / dec 15 2027
    final md = s.take(
      RegExp(
        '\\b$prep($monthNames)\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(\\d{4}))?\\b',
      ),
    );
    if (md != null) {
      final d = _resolveDayMonth(
        today,
        int.parse(md.group(2)!),
        _months[md.group(1)!]!,
        md.group(3),
      );
      if (d != null) return _DateMatch(d, _fmtDate(d));
    }
    // 15 dec / 15th of december
    final dm = s.take(
      RegExp(
        '\\b$prep(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?($monthNames)\\b(?:,?\\s+(\\d{4}))?',
      ),
    );
    if (dm != null) {
      final d = _resolveDayMonth(
        today,
        int.parse(dm.group(1)!),
        _months[dm.group(2)!]!,
        dm.group(3),
      );
      if (d != null) return _DateMatch(d, _fmtDate(d));
    }
    // 15/12 or 15/12/2026
    final num = s.take(
      RegExp('\\b$prep(\\d{1,2})[/.](\\d{1,2})(?:[/.](\\d{2,4}))?\\b'),
    );
    if (num != null) {
      final a = int.parse(num.group(1)!);
      final b = int.parse(num.group(2)!);
      final d = _resolveDayMonth(
        today,
        monthFirst ? b : a,
        monthFirst ? a : b,
        num.group(3),
      );
      if (d != null) return _DateMatch(d, _fmtDate(d));
    }
    return null;
  }

  int? _takeTime(_Scanner s) {
    if (s.take(RegExp(r'\b(?:at\s+)?noon\b')) != null) return 12 * 60;
    if (s.take(RegExp(r'\b(?:at\s+)?midnight\b')) != null) return 0;

    final ampm = s.take(
      RegExp(
        r'\b(?:at\s+|@\s*)?(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)(?=\s|$|[,.!?])',
      ),
    );
    if (ampm != null) {
      var h = int.parse(ampm.group(1)!);
      final m = int.parse(ampm.group(2) ?? '0');
      if (h < 1 || h > 12 || m > 59) return null;
      final pm = ampm.group(3)!.startsWith('p');
      if (h == 12) h = 0;
      return (h + (pm ? 12 : 0)) * 60 + m;
    }
    final h24 = s.take(
      RegExp(r'\b(?:at\s+|@\s*)?([01]?\d|2[0-3]):([0-5]\d)\b'),
    );
    if (h24 != null) {
      return int.parse(h24.group(1)!) * 60 + int.parse(h24.group(2)!);
    }
    // "at 3" — assume business hours: 1-7 → afternoon.
    final bare = s.take(RegExp(r'\b(?:at|@)\s*(\d{1,2})\b(?!\s*(?:/|\.\d|%))'));
    if (bare != null) {
      var h = int.parse(bare.group(1)!);
      if (h > 23) return null;
      if (h >= 1 && h <= 7) h += 12;
      return h * 60;
    }
    if (s.take(RegExp(r'\b(?:in\s+the\s+|this\s+)?morning\b')) != null) {
      return 9 * 60;
    }
    if (s.take(RegExp(r'\b(?:in\s+the\s+|this\s+)?afternoon\b')) != null) {
      return 14 * 60;
    }
    if (s.take(RegExp(r'\b(?:in\s+the\s+|this\s+)?evening\b')) != null) {
      return 19 * 60;
    }
    return null;
  }

  Priority? _takePriority(_Scanner s, List<String> recognised) {
    final rules = <(RegExp, Priority)>[
      (RegExp(r'(^|\s)!!!(?=\s|$)'), Priority.critical),
      (RegExp(r'\b(p1|urgent|critical|asap)\b'), Priority.critical),
      (RegExp(r'(^|\s)!!(?=\s|$)'), Priority.high),
      (RegExp(r'\b(p2|high\s+priority|important)\b'), Priority.high),
      (RegExp(r'(^|\s)!(?=\s|$)'), Priority.medium),
      (RegExp(r'\b(p3|medium\s+priority)\b'), Priority.medium),
      (RegExp(r'\b(p4|low\s+priority)\b'), Priority.low),
    ];
    for (final (re, p) in rules) {
      if (s.take(re) != null) {
        recognised.add('${p.label} priority');
        return p;
      }
    }
    return null;
  }

  /// Takes the tags out of the text. In a [note], whose text is kept as
  /// written, only #words are tags: an @mention or a number (#42) is part
  /// of what it says.
  _TagResult _takeTags(
    _Scanner s,
    List<String> recognised, {
    bool note = false,
  }) {
    LifeEnvironment? env;
    final tags = <String>[];
    final pattern = note
        ? RegExp(r'(^|\s)#(?!\d+(?:\s|$))([\w-]+)')
        : RegExp(r'(^|\s)[#@]([\w-]+)');
    for (final m in s.takeAll(pattern)) {
      final tag = m.group(2)!;
      final lower = tag.toLowerCase();
      if (lower == 'work') {
        env = LifeEnvironment.work;
        recognised.add('Work');
      } else if (lower == 'personal' || lower == 'home' || lower == 'life') {
        env = LifeEnvironment.personal;
        recognised.add('Personal');
      } else {
        tags.add(tag);
        recognised.add('#$tag');
      }
    }
    return _TagResult(env, tags);
  }

  LifeEnvironment? _inferEnvironment(String text, LifeEnvironment? fallback) {
    final lower = text.toLowerCase();
    for (final p in projects) {
      if (p.name.trim().isNotEmpty &&
          _containsWord(lower, p.name.toLowerCase())) {
        return p.environment;
      }
    }
    final work = _workWords.where((w) => _containsWord(lower, w)).length;
    final personal = _personalWords
        .where((w) => _containsWord(lower, w))
        .length;
    if (work > personal) return LifeEnvironment.work;
    if (personal > work) return LifeEnvironment.personal;
    return fallback;
  }

  static bool _containsWord(String haystack, String word) => RegExp(
    '(^|[^a-z0-9])${RegExp.escape(word)}(\$|[^a-z0-9])',
  ).hasMatch(haystack);

  static String _cleanTitle(String text) {
    var t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Drop dangling connectors left behind by removed date/time phrases.
    final dangling = RegExp(
      r'(\s+(at|on|by|due|before|from|for|in|and|,|-))+$',
      caseSensitive: false,
    );
    final leading = RegExp(r'^((to|at|on|by)\s+)', caseSensitive: false);
    t = t.replaceAll(dangling, '').replaceAll(leading, '').trim();
    t = t.replaceAll(RegExp(r'\s+([,.!?])'), r'$1');
    t = t.replaceAll(RegExp(r'[,\s]+$'), '');
    if (t.isEmpty) return t;
    return t[0].toUpperCase() + t.substring(1);
  }

  static double _amount(String raw) {
    final r = raw.trim();
    if (r.startsWith('half')) return 0.5;
    if (r == 'a' || r == 'an') return 1;
    return double.tryParse(r) ?? 1;
  }

  static DateTime? _resolveDayMonth(
    DateTime today,
    int day,
    int month,
    String? yearRaw,
  ) {
    if (yearRaw != null) {
      var year = int.parse(yearRaw);
      if (year < 100) year += 2000;
      return _safeDate(year, month, day);
    }
    final thisYear = _safeDate(today.year, month, day);
    if (thisYear == null) return null;
    // A date that already passed this year means next year.
    return thisYear.isBefore(today)
        ? _safeDate(today.year + 1, month, day)
        : thisYear;
  }

  static DateTime? _safeDate(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1) return null;
    final date = DateTime(y, m, d);
    return date.month == m ? date : null;
  }

  static DateTime _nextMatching(
    DateTime from,
    List<int> weekdays, {
    required bool inclusive,
  }) {
    for (var i = inclusive ? 0 : 1; i <= 7; i++) {
      final d = _addDays(from, i);
      if (weekdays.contains(d.weekday)) return d;
    }
    return _addDays(from, 7);
  }

  static bool _sameIsoWeek(DateTime a, DateTime b) {
    final mondayA = _addDays(a, -(a.weekday - 1));
    final mondayB = _addDays(b, -(b.weekday - 1));
    return mondayA == mondayB;
  }

  static DateTime _addDays(DateTime d, int n) =>
      DateTime(d.year, d.month, d.day + n);

  static String _fmtTime(int minuteOfDay) {
    final h = minuteOfDay ~/ 60;
    final m = minuteOfDay % 60;
    final h12 = h % 12 == 0 ? 12 : h % 12;
    final suffix = h < 12 ? 'AM' : 'PM';
    return m == 0
        ? '$h12 $suffix'
        : '$h12:${m.toString().padLeft(2, '0')} $suffix';
  }

  static String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _fmtDuration(int minutes) {
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h h' : '$h h $m min';
  }
}

class _DateMatch {
  _DateMatch(this.date, this.label, {this.impliedMinute});
  final DateTime date;
  final String label;
  final int? impliedMinute;
}

class _RecurrenceMatch {
  _RecurrenceMatch(this.rule, this.firstDate, this.label);
  final RecurrenceRule rule;
  final DateTime firstDate;
  final String label;
}

class _TagResult {
  _TagResult(this.env, this.tags);
  final LifeEnvironment? env;
  final List<String> tags;
}

/// Matches regexes against a lower-cased copy of the input and blanks out
/// consumed spans so later rules and the final title don't see them.
class _Scanner {
  _Scanner(String input)
    : _original = input.split(''),
      _lower = input.split('').map(_lowerSameLength).toList();

  /// Lower-cases one UTF-16 unit, keeping it as-is if lower-casing would
  /// change the length (so spans in both copies stay aligned).
  static String _lowerSameLength(String c) {
    final l = c.toLowerCase();
    return l.length == 1 ? l : c;
  }

  final List<String> _original;
  final List<String> _lower;

  RegExpMatch? take(RegExp re) {
    final m = re.firstMatch(_lower.join());
    if (m == null) return null;
    _blank(m.start, m.end);
    return m;
  }

  /// Like [take] for every match, but groups keep the original casing.
  List<RegExpMatch> takeAll(RegExp re) {
    final source = _original.join();
    final cased = RegExp(re.pattern, caseSensitive: false);
    final result = <RegExpMatch>[];
    for (final m in re.allMatches(_lower.join()).toList()) {
      final span = source.substring(m.start, m.end);
      result.add(cased.firstMatch(span) ?? m);
      _blank(m.start, m.end);
    }
    return result;
  }

  void _blank(int start, int end) {
    for (var i = start; i < end; i++) {
      _original[i] = ' ';
      _lower[i] = ' ';
    }
  }

  /// Like [remaining] but keeps line breaks (notes are kept verbatim):
  /// only the gaps left by removed tokens are tidied.
  String remainingKeepingLines() => _original
      .join()
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trimRight())
      .join('\n')
      .trim();

  String remaining() => _original.join().replaceAll(RegExp(r'\s+'), ' ').trim();
}
