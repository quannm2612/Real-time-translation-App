/// Bộ đọc CSV cho kết quả giống hệt `csv.reader` của Python (kiểu "excel"),
/// khi file được mở với `newline=""` như trong src/glossary.py.
///
/// Mô phỏng đúng máy trạng thái của module `_csv` trong CPython:
/// - Dấu ngoặc kép chỉ có ý nghĩa ở đầu ô; `""` trong ô có ngoặc là một dấu ngoặc kép.
/// - Ô có ngoặc được phép chứa xuống dòng.
/// - Dòng trống cho ra bản ghi rỗng `[]`.
/// - Ô dài quá 131072 ký tự → lỗi "field larger than field limit (131072)".
library;

class PyCsvError implements Exception {
  final String message;
  PyCsvError(this.message);

  @override
  String toString() => message;
}

const int pyCsvFieldLimit = 131072;

enum _State { startRecord, startField, inField, inQuotedField, quoteInQuotedField, eatCrnl }

const int _eol = -1;
const int _cr = 0x0D;
const int _lf = 0x0A;
const int _quote = 0x22;
const int _comma = 0x2C;

/// Tách văn bản thành các dòng giống `newline=""`: kết thúc bởi \n, \r hoặc \r\n, giữ nguyên ký tự xuống dòng.
List<List<int>> _splitLines(String content) {
  final runes = content.runes.toList();
  final lines = <List<int>>[];
  var start = 0;
  var i = 0;
  while (i < runes.length) {
    final c = runes[i];
    if (c == _lf) {
      lines.add(runes.sublist(start, i + 1));
      i++;
      start = i;
    } else if (c == _cr) {
      if (i + 1 < runes.length && runes[i + 1] == _lf) {
        lines.add(runes.sublist(start, i + 2));
        i += 2;
      } else {
        lines.add(runes.sublist(start, i + 1));
        i++;
      }
      start = i;
    } else {
      i++;
    }
  }
  if (start < runes.length) lines.add(runes.sublist(start));
  return lines;
}

/// Đọc lần lượt từng bản ghi. Lỗi (nếu có) được ném ra đúng lúc gặp, giống Python.
Iterable<List<String>> readPyCsv(String content) sync* {
  final lines = _splitLines(content);
  var lineIndex = 0;

  while (true) {
    var fields = <String>[];
    var field = StringBuffer();
    var fieldLen = 0;
    var state = _State.startRecord;

    void saveField() {
      fields.add(field.toString());
      field = StringBuffer();
      fieldLen = 0;
    }

    void addChar(int c) {
      if (fieldLen >= pyCsvFieldLimit) {
        throw PyCsvError('field larger than field limit ($pyCsvFieldLimit)');
      }
      field.writeCharCode(c);
      fieldLen++;
    }

    void process(int c) {
      switch (state) {
        case _State.startRecord:
          if (c == _eol) return; // dòng trống → bản ghi rỗng
          if (c == _lf || c == _cr) {
            state = _State.eatCrnl;
            return;
          }
          state = _State.startField;
          _startField(c, (s) => state = s, saveField, addChar);
        case _State.startField:
          _startField(c, (s) => state = s, saveField, addChar);
        case _State.inField:
          if (c == _lf || c == _cr || c == _eol) {
            saveField();
            state = c == _eol ? _State.startRecord : _State.eatCrnl;
          } else if (c == _comma) {
            saveField();
            state = _State.startField;
          } else {
            addChar(c);
          }
        case _State.inQuotedField:
          if (c == _eol) {
            // xuống dòng đã nằm trong nội dung dòng
          } else if (c == _quote) {
            state = _State.quoteInQuotedField;
          } else {
            addChar(c);
          }
        case _State.quoteInQuotedField:
          if (c == _quote) {
            addChar(c);
            state = _State.inQuotedField;
          } else if (c == _comma) {
            saveField();
            state = _State.startField;
          } else if (c == _lf || c == _cr || c == _eol) {
            saveField();
            state = c == _eol ? _State.startRecord : _State.eatCrnl;
          } else {
            addChar(c);
            state = _State.inField;
          }
        case _State.eatCrnl:
          if (c == _lf || c == _cr) {
            // bỏ qua
          } else if (c == _eol) {
            state = _State.startRecord;
          } else {
            throw PyCsvError(
              "new-line character seen in unquoted field - do you need to open the file with newline=''?",
            );
          }
      }
    }

    var gotRecord = false;
    do {
      if (lineIndex >= lines.length) {
        // Hết file
        if (fieldLen != 0 || state == _State.inQuotedField) {
          saveField();
          gotRecord = true;
          break;
        }
        return;
      }
      final line = lines[lineIndex++];
      for (final c in line) {
        process(c);
      }
      process(_eol);
      gotRecord = true;
    } while (state != _State.startRecord);

    if (gotRecord) yield fields;
  }
}

void _startField(
  int c,
  void Function(_State) setState,
  void Function() saveField,
  void Function(int) addChar,
) {
  if (c == _lf || c == _cr || c == _eol) {
    saveField();
    setState(c == _eol ? _State.startRecord : _State.eatCrnl);
  } else if (c == _quote) {
    setState(_State.inQuotedField);
  } else if (c == _comma) {
    saveField();
  } else {
    addChar(c);
    setState(_State.inField);
  }
}
