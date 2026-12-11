/// How often a category is used, overall or within one project.
class CategoryUsage {
  const CategoryUsage(this.category, this.count, {this.projectId});
  final String category;
  final int count;
  final String? projectId;
}

/// Splits on anything that isn't a letter, digit or combining mark, in any
/// script, so "R&D", "Sales/Leads", Arabic and accented names all work.
final _separators = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

List<String> _words(String s) =>
    s.toLowerCase().split(_separators).where((w) => w.isNotEmpty).toList();

String _singular(String w) =>
    w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w;

/// Suggests a category for a new task from the ones already in use (pure
/// Dart, offline). Returns null when nothing fits: categories are never
/// invented.
///
/// 1. A category named in the title ("Pay electricity bill" -> Bills),
///    ignoring case, punctuation and a plural "s". Single words need 3+
///    letters ("Go" won't match).
/// 2. Else a matched project: the category its tasks use most.
///
/// Ties go to the most used, then alphabetically. "Bills" and "bills" count
/// as one.
String? suggestCategory({
  required String title,
  String? projectId,
  required List<CategoryUsage> usage,
}) {
  // Merge case variants; show the most used spelling.
  final totals = <String, int>{};
  final spelling = <String, (String, int)>{};
  for (final u in usage) {
    final key = u.category.trim().toLowerCase();
    if (key.isEmpty) continue;
    totals[key] = (totals[key] ?? 0) + u.count;
    final seen = spelling[key];
    if (seen == null || u.count > seen.$2) {
      spelling[key] = (u.category, u.count);
    }
  }

  int byUse(String a, String b) {
    final c = (totals[b] ?? 0).compareTo(totals[a] ?? 0);
    return c != 0 ? c : a.compareTo(b);
  }

  final words = _words(title);
  final stems = {for (final w in words) _singular(w)};
  final text = ' ${words.join(' ')} ';
  final named = totals.keys.where((key) {
    final parts = _words(key);
    if (parts.isEmpty) return false;
    if (parts.length == 1) {
      return parts.single.length >= 3 &&
          stems.contains(_singular(parts.single));
    }
    return text.contains(' ${parts.join(' ')} ');
  }).toList()..sort(byUse);
  if (named.isNotEmpty) return spelling[named.first]!.$1;

  if (projectId != null) {
    final inProject = <String, int>{};
    for (final u in usage.where((u) => u.projectId == projectId)) {
      final key = u.category.trim().toLowerCase();
      if (key.isEmpty) continue;
      inProject[key] = (inProject[key] ?? 0) + u.count;
    }
    if (inProject.isNotEmpty) {
      final keys = inProject.keys.toList()
        ..sort((a, b) {
          final c = inProject[b]!.compareTo(inProject[a]!);
          return c != 0 ? c : a.compareTo(b);
        });
      return spelling[keys.first]!.$1;
    }
  }
  return null;
}
