/// Applies the app's Indonesian subtitle wording consistently in-place.
class SubtitleNaturalizer {
  SubtitleNaturalizer._();

  static String naturalize(String content, {required String extension}) {
    final ext = extension.toLowerCase();
    final lines = content.split(RegExp(r'\r?\n'));
    final output = <String>[];

    for (final line in lines) {
      if (ext == '.ass' || ext == '.ssa') {
        if (line.startsWith('Dialogue:')) {
          final fields = line.split(',');
          // ASS Dialogue has 9 metadata fields followed by the subtitle text.
          if (fields.length >= 10) {
            fields[9] = _naturalizeText(fields.sublist(9).join(','));
            output.add(fields.sublist(0, 9).join(',') + ',' + fields[9]);
            continue;
          }
        }
        output.add(line);
        continue;
      }

      // Never touch WebVTT/SRT timing, cue identifiers, or file headers.
      final trimmed = line.trim();
      if (trimmed.isEmpty ||
          trimmed == 'WEBVTT' ||
          trimmed.startsWith('NOTE') ||
          trimmed.startsWith('STYLE') ||
          trimmed.startsWith('REGION') ||
          RegExp(r'^\d+$').hasMatch(trimmed) ||
          trimmed.contains('-->')) {
        output.add(line);
      } else {
        output.add(_naturalizeText(line));
      }
    }

    return output.join('\n');
  }

  static String _naturalizeText(String text) {
    // Apply on every load, including already-formal sentences. These are
    // deliberate vocabulary choices, not a "rough language detected" gate.
    const replacements = <String, String>{
      'enggak': 'tidak',
      'nggak': 'tidak',
      ' gak ': ' tidak ',
      'banget': 'sangat',
      'bakal': 'akan',
      'saya': 'aku',
      'anda': 'kamu',
    };

    var result = text;
    for (final entry in replacements.entries) {
      result = result.replaceAll(
        RegExp('\\b${RegExp.escape(entry.key.trim())}\\b', caseSensitive: false),
        entry.value.trim(),
      );
    }
    return result;
  }
}
