import 'dart:convert';
import 'package:archive/archive.dart';

/// Native OOXML workbook: numeric cells stay numeric, identifiers stay text.
List<int> inventoryWorkbook(List<String> headers, List<List<Object>> rows,
    {List<double>? columnWidths}) {
  if (columnWidths != null && columnWidths.length != headers.length) {
    throw ArgumentError('Column widths must match exported headers');
  }
  String escape(Object value) => value
      .toString()
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
  String column(int i) {
    var result = '';
    for (var n = i + 1; n > 0; n = (n - 1) ~/ 26) {
      result = String.fromCharCode(65 + (n - 1) % 26) + result;
    }
    return result;
  }

  final data = [headers.cast<Object>(), ...rows];
  final sheet = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" state="frozen"/></sheetView></sheetViews><cols>');
  for (var c = 0; c < headers.length; c++) {
    final width = columnWidths == null
        ? (c == 1 ? 26.0 : 18.0)
        : ((columnWidths[c] - 5) / 7).clamp(4.0, 255.0);
    sheet.write(
        '<col min="${c + 1}" max="${c + 1}" width="${width.toStringAsFixed(2)}" customWidth="1"/>');
  }
  sheet.write('</cols><sheetData>');
  for (var r = 0; r < data.length; r++) {
    sheet.write('<row r="${r + 1}">');
    for (var c = 0; c < data[r].length; c++) {
      final v = data[r][c], ref = '${column(c)}${r + 1}';
      if (v is num) {
        sheet.write('<c r="$ref"><v>$v</v></c>');
      } else {
        sheet.write(
            '<c r="$ref" t="inlineStr"${r == 0 ? ' s="1"' : ''}><is><t xml:space="preserve">${escape(v)}</t></is></c>');
      }
    }
    sheet.write('</row>');
  }
  sheet.write('</sheetData>');
  if (headers.isNotEmpty) {
    sheet.write(
        '<autoFilter ref="A1:${column(headers.length - 1)}${data.length}"/>');
  }
  sheet.write('</worksheet>');
  final archive = Archive();
  void add(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('[Content_Types].xml',
      '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>');
  add('_rels/.rels',
      '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  add('xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="库存明细" sheetId="1" r:id="rId1"/></sheets></workbook>');
  add('xl/_rels/workbook.xml.rels',
      '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>');
  add('xl/styles.xml',
      '<?xml version="1.0"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Microsoft YaHei"/></font><font><b/><sz val="11"/><name val="Microsoft YaHei"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>');
  add('xl/worksheets/sheet1.xml', sheet.toString());
  return ZipEncoder().encode(archive);
}
