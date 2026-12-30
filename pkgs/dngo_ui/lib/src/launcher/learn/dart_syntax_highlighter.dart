import 'package:dartnative/dartnative.dart';

/// Semantic token kinds emitted by [DartCodeTokenizer].
enum DartTokenKind {
  whitespace,
  comment,
  string,
  interpolation,
  number,
  annotation,
  controlKeyword,
  keyword,
  type,
  function,
  enumValue,
  parameter,
  variable,
  punctuation,
}

/// A single lexical token with its exact source slice.
class DartToken {
  const DartToken(this.text, this.kind);

  final String text;
  final DartTokenKind kind;
}

/// Color theme matching VS Code Dark+ / Light+ (inspired by Carbon code cards).
class DartSyntaxTheme {
  const DartSyntaxTheme({
    required this.isDark,
    required this.background,
    required this.border,
    required this.plainText,
    required this.lineNumber,
    required this.comment,
    required this.string,
    required this.interpolation,
    required this.number,
    required this.annotation,
    required this.controlKeyword,
    required this.keyword,
    required this.type,
    required this.function,
    required this.enumValue,
    required this.parameter,
    required this.variable,
    required this.punctuation,
    required this.activeLineBg,
    required this.addedLineBg,
    required this.changedLineBg,
    required this.mutedIcon,
    required this.bracketColors,
    required this.unmatchedBracket,
  });

  final bool isDark;
  final Color background;
  final Color border;
  final Color plainText;
  final Color lineNumber;
  final Color comment;
  final Color string;
  final Color interpolation;
  final Color number;
  final Color annotation;
  final Color controlKeyword;
  final Color keyword;
  final Color type;
  final Color function;
  final Color enumValue;
  final Color parameter;
  final Color variable;
  final Color punctuation;
  final Color activeLineBg;
  final Color addedLineBg;
  final Color changedLineBg;
  final Color mutedIcon;
  final List<Color> bracketColors;
  final Color unmatchedBracket;

  Color colorFor(DartTokenKind kind) => switch (kind) {
        DartTokenKind.whitespace => plainText,
        DartTokenKind.comment => comment,
        DartTokenKind.string => string,
        DartTokenKind.interpolation => interpolation,
        DartTokenKind.number => number,
        DartTokenKind.annotation => annotation,
        DartTokenKind.controlKeyword => controlKeyword,
        DartTokenKind.keyword => keyword,
        DartTokenKind.type => type,
        DartTokenKind.function => function,
        DartTokenKind.enumValue => enumValue,
        DartTokenKind.parameter => parameter,
        DartTokenKind.variable => variable,
        DartTokenKind.punctuation => punctuation,
      };

  static const DartSyntaxTheme dark = DartSyntaxTheme(
    isDark: true,
    background: Color(0xFF1E1E1E),
    border: Color(0xFF2D2D2D),
    plainText: Color(0xFFD4D4D4),
    lineNumber: Color(0xFF6E7681),
    comment: Color(0xFF6A9955),
    string: Color(0xFFCE9178),
    interpolation: Color(0xFF569CD6),
    number: Color(0xFFB5CEA8),
    annotation: Color(0xFFDCDCAA),
    controlKeyword: Color(0xFFC586C0),
    keyword: Color(0xFF569CD6),
    type: Color(0xFF4EC9B0),
    function: Color(0xFFDCDCAA),
    enumValue: Color(0xFF4FC1FF),
    parameter: Color(0xFF9CDCFE),
    variable: Color(0xFF9CDCFE),
    punctuation: Color(0xFFD4D4D4),
    activeLineBg: Color(0x18FFFFFF),
    addedLineBg: Color(0x2234C759),
    changedLineBg: Color(0x22F5A524),
    mutedIcon: Color(0xFF858585),
    bracketColors: <Color>[
      Color(0xFFFFD700), // Gold (level 0)
      Color(0xFFDA70D6), // Orchid (level 1)
      Color(0xFF179FFF), // Sky Blue (level 2)
    ],
    unmatchedBracket: Color(0xFFF85149),
  );

  static const DartSyntaxTheme light = DartSyntaxTheme(
    isDark: false,
    background: Color(0xFFFAFAFA),
    border: Color(0xFFE5E7EB),
    plainText: Color(0xFF24292F),
    lineNumber: Color(0xFF9CA3AF),
    comment: Color(0xFF008000),
    string: Color(0xFFA31515),
    interpolation: Color(0xFF0000FF),
    number: Color(0xFF098658),
    annotation: Color(0xFF795E26),
    controlKeyword: Color(0xFFAF00DB),
    keyword: Color(0xFF0000FF),
    type: Color(0xFF0E7490),
    function: Color(0xFF8A5A00),
    enumValue: Color(0xFF0070C1),
    parameter: Color(0xFF001080),
    variable: Color(0xFF001080),
    punctuation: Color(0xFF24292F),
    activeLineBg: Color(0x0D000000),
    addedLineBg: Color(0x1A22A04A),
    changedLineBg: Color(0x1AD98200),
    mutedIcon: Color(0xFF6B7280),
    bracketColors: <Color>[
      Color(0xFF0431FA), // Royal Blue (level 0)
      Color(0xFF319331), // Forest Green (level 1)
      Color(0xFF7B3814), // Warm Amber (level 2)
    ],
    unmatchedBracket: Color(0xFFCF222E),
  );
}

/// Pure-Dart state-aware lexer for syntax highlighting Dart code snippets.
///
/// Uses `List<String>` instead of `Set<String>` literals so it runs safely
/// under `tom_d4rt_ast`.
class DartCodeTokenizer {
  static const List<String> _controlKeywords = <String>[
    'async',
    'await',
    'break',
    'case',
    'catch',
    'continue',
    'default',
    'do',
    'else',
    'finally',
    'for',
    'if',
    'in',
    'rethrow',
    'return',
    'switch',
    'sync',
    'throw',
    'try',
    'while',
    'yield',
  ];

  static const List<String> _keywords = <String>[
    'abstract',
    'as',
    'base',
    'class',
    'const',
    'covariant',
    'deferred',
    'dynamic',
    'enum',
    'export',
    'extends',
    'extension',
    'external',
    'factory',
    'false',
    'final',
    'get',
    'hide',
    'implements',
    'import',
    'interface',
    'is',
    'late',
    'library',
    'mixin',
    'new',
    'null',
    'on',
    'operator',
    'part',
    'required',
    'sealed',
    'set',
    'show',
    'static',
    'super',
    'this',
    'true',
    'typedef',
    'var',
    'void',
    'with',
  ];

  static const List<String> _primitiveTypes = <String>[
    'bool',
    'double',
    'int',
    'num',
    'String',
    'Object',
    'Function',
    'Future',
    'Stream',
    'List',
    'Map',
    'Set',
    'Iterable',
    'Duration',
    'DateTime',
  ];

  /// Tokenizes a single line of Dart source while preserving every space.
  static List<DartToken> tokenizeLine(String line) {
    final tokens = <DartToken>[];
    final len = line.length;
    int i = 0;

    while (i < len) {
      final ch = line[i];

      // 1. Whitespace (preserve exact indentation)
      if (ch == ' ' || ch == '\t') {
        final start = i;
        while (i < len && (line[i] == ' ' || line[i] == '\t')) {
          i++;
        }
        tokens.add(DartToken(line.substring(start, i), DartTokenKind.whitespace));
        continue;
      }

      // 2. Line comments (`//`, `///`)
      if (ch == '/' && i + 1 < len && line[i + 1] == '/') {
        tokens.add(DartToken(line.substring(i), DartTokenKind.comment));
        break;
      }

      // 3. Inline block comments (`/* ... */`)
      if (ch == '/' && i + 1 < len && line[i + 1] == '*') {
        final endIdx = line.indexOf('*/', i + 2);
        if (endIdx == -1) {
          tokens.add(DartToken(line.substring(i), DartTokenKind.comment));
          break;
        }
        tokens.add(
          DartToken(line.substring(i, endIdx + 2), DartTokenKind.comment),
        );
        i = endIdx + 2;
        continue;
      }

      // 4. Annotations (`@override`)
      if (ch == '@' && i + 1 < len && _isIdentStart(line[i + 1])) {
        final start = i;
        i++;
        while (i < len && _isIdentPart(line[i])) {
          i++;
        }
        tokens.add(
          DartToken(line.substring(start, i), DartTokenKind.annotation),
        );
        continue;
      }

      // 5. Raw strings (`r'...'`, `r"..."`)
      if (ch == 'r' &&
          i + 1 < len &&
          (line[i + 1] == "'" || line[i + 1] == '"')) {
        final quote = line[i + 1];
        final start = i;
        i += 2;
        while (i < len && line[i] != quote) {
          i++;
        }
        if (i < len) i++;
        tokens.add(DartToken(line.substring(start, i), DartTokenKind.string));
        continue;
      }

      // 6. Strings (`'...'`, `"..."`) with interpolation highlighting
      if (ch == "'" || ch == '"') {
        i = _consumeString(line, i, ch, tokens);
        continue;
      }

      // 7. Numbers (hex `0x...`, decimal, float)
      if (_isDigit(ch)) {
        final start = i;
        if (ch == '0' &&
            i + 1 < len &&
            (line[i + 1] == 'x' || line[i + 1] == 'X')) {
          i += 2;
          while (i < len && _isHexDigit(line[i])) {
            i++;
          }
        } else {
          while (i < len && _isDigit(line[i])) {
            i++;
          }
          if (i + 1 < len && line[i] == '.' && _isDigit(line[i + 1])) {
            i++;
            while (i < len && _isDigit(line[i])) {
              i++;
            }
          }
        }
        tokens.add(DartToken(line.substring(start, i), DartTokenKind.number));
        continue;
      }

      // 8. Identifiers, keywords, types, functions, methods, enums, parameters
      if (_isIdentStart(ch)) {
        final start = i;
        while (i < len && _isIdentPart(line[i])) {
          i++;
        }
        final word = line.substring(start, i);
        final nextNonSpace = _nextNonSpaceIndex(line, i);
        final nextChar = nextNonSpace < len ? line[nextNonSpace] : '';
        final prevKind = _lastMeaningfulTokenKind(tokens);
        final prevText = _lastMeaningfulTokenText(tokens);

        final DartTokenKind kind;
        if (_controlKeywords.contains(word)) {
          kind = DartTokenKind.controlKeyword;
        } else if (_keywords.contains(word)) {
          kind = DartTokenKind.keyword;
        } else if (_primitiveTypes.contains(word)) {
          kind = DartTokenKind.type;
        } else if (nextChar == ':' && prevText != '?') {
          kind = DartTokenKind.parameter;
        } else if (nextChar == '(') {
          kind = _isUpperCase(word[0])
              ? DartTokenKind.type
              : DartTokenKind.function;
        } else if (prevText == '.' && prevKind == DartTokenKind.punctuation) {
          final prevPrevKind = _secondLastMeaningfulTokenKind(tokens);
          kind = prevPrevKind == DartTokenKind.type
              ? DartTokenKind.enumValue
              : DartTokenKind.variable;
        } else if (_isUpperCase(word[0])) {
          kind = DartTokenKind.type;
        } else {
          kind = DartTokenKind.variable;
        }

        tokens.add(DartToken(word, kind));
        continue;
      }

      // 9. Multi-character arrow / operators
      if (i + 1 < len) {
        final two = line.substring(i, i + 2);
        if (two == '=>' ||
            two == '==' ||
            two == '!=' ||
            two == '<=' ||
            two == '>=' ||
            two == '&&' ||
            two == '||' ||
            two == '??' ||
            two == '?.') {
          tokens.add(DartToken(two, DartTokenKind.punctuation));
          i += 2;
          continue;
        }
      }

      // 10. Single-character punctuation
      tokens.add(DartToken(ch, DartTokenKind.punctuation));
      i++;
    }

    return tokens;
  }

  static int _consumeString(
    String line,
    int start,
    String quote,
    List<DartToken> tokens,
  ) {
    final len = line.length;
    int i = start;
    int bufStart = start;
    i++; // opening quote

    while (i < len) {
      final ch = line[i];
      if (ch == r'\' && i + 1 < len) {
        i += 2;
        continue;
      }
      if (ch == r'$' && i + 1 < len) {
        if (i > bufStart) {
          tokens.add(
            DartToken(line.substring(bufStart, i), DartTokenKind.string),
          );
        }
        if (line[i + 1] == '{') {
          final closeIdx = line.indexOf('}', i + 2);
          final end = closeIdx == -1 ? len : closeIdx + 1;
          tokens.add(
            DartToken(line.substring(i, end), DartTokenKind.interpolation),
          );
          i = end;
          bufStart = i;
          continue;
        } else if (_isIdentStart(line[i + 1])) {
          final interpStart = i;
          i += 2;
          while (i < len && _isIdentPart(line[i])) {
            i++;
          }
          tokens.add(
            DartToken(
              line.substring(interpStart, i),
              DartTokenKind.interpolation,
            ),
          );
          bufStart = i;
          continue;
        }
      }
      if (ch == quote) {
        i++; // closing quote
        break;
      }
      i++;
    }

    if (i > bufStart) {
      tokens.add(DartToken(line.substring(bufStart, i), DartTokenKind.string));
    }
    return i;
  }

  static int _nextNonSpaceIndex(String line, int start) {
    int i = start;
    while (i < line.length && (line[i] == ' ' || line[i] == '\t')) {
      i++;
    }
    return i;
  }

  static DartTokenKind? _lastMeaningfulTokenKind(List<DartToken> tokens) {
    for (int i = tokens.length - 1; i >= 0; i--) {
      if (tokens[i].kind != DartTokenKind.whitespace) {
        return tokens[i].kind;
      }
    }
    return null;
  }

  static String? _lastMeaningfulTokenText(List<DartToken> tokens) {
    for (int i = tokens.length - 1; i >= 0; i--) {
      if (tokens[i].kind != DartTokenKind.whitespace) {
        return tokens[i].text;
      }
    }
    return null;
  }

  static DartTokenKind? _secondLastMeaningfulTokenKind(List<DartToken> tokens) {
    int seen = 0;
    for (int i = tokens.length - 1; i >= 0; i--) {
      if (tokens[i].kind != DartTokenKind.whitespace) {
        seen++;
        if (seen == 2) {
          return tokens[i].kind;
        }
      }
    }
    return null;
  }

  static bool _isIdentStart(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 65 && c <= 90) ||
        (c >= 97 && c <= 122) ||
        c == 95 ||
        c == 36;
  }

  static bool _isIdentPart(String ch) {
    final c = ch.codeUnitAt(0);
    return _isIdentStart(ch) || (c >= 48 && c <= 57);
  }

  static bool _isDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 48 && c <= 57;
  }

  static bool _isHexDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return _isDigit(ch) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102);
  }

  static bool _isUpperCase(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 65 && c <= 90;
  }
}

/// Computes VS Code–style multi-line bracket pair colors across a Dart code
/// block, skipping brackets inside comments and string literals.
class DartBracketPairColorizer {
  static List<List<Color?>> colorizeLines(
    List<String> lines,
    DartSyntaxTheme theme,
  ) {
    final stack = <int>[];
    final palette = theme.bracketColors;
    final results = <List<Color?>>[];

    for (final line in lines) {
      final colors = List<Color?>.filled(line.length, null);
      bool inSingle = false;
      bool inDouble = false;

      for (int i = 0; i < line.length; i++) {
        final ch = line[i];

        if (!inSingle && !inDouble && ch == '/' && i + 1 < line.length) {
          if (line[i + 1] == '/') {
            // Line comment: ignore the rest of the line.
            break;
          }
        }

        if (ch == '\\' && (inSingle || inDouble)) {
          i++;
          continue;
        }
        if (ch == "'" && !inDouble) {
          inSingle = !inSingle;
          continue;
        }
        if (ch == '"' && !inSingle) {
          inDouble = !inDouble;
          continue;
        }
        if (inSingle || inDouble) continue;

        final openKind = _openKind(ch);
        if (openKind != 0) {
          colors[i] = palette[stack.length % palette.length];
          stack.add(openKind);
        } else {
          final closeKind = _closeKind(ch);
          if (closeKind != 0) {
            if (stack.isNotEmpty && stack[stack.length - 1] == closeKind) {
              stack.removeLast();
              colors[i] = palette[stack.length % palette.length];
            } else {
              colors[i] = theme.unmatchedBracket;
            }
          }
        }
      }

      results.add(colors);
    }

    return results;
  }

  static int _openKind(String ch) {
    if (ch == '(') return 1;
    if (ch == '[') return 2;
    if (ch == '{') return 3;
    return 0;
  }

  static int _closeKind(String ch) {
    if (ch == ')') return 1;
    if (ch == ']') return 2;
    if (ch == '}') return 3;
    return 0;
  }
}
