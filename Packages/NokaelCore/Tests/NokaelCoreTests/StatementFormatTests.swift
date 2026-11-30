import Foundation
import Testing
import Compression
@testable import NokaelCore

/// Excel, OFX and camt.053 files become the same table a CSV gives, in any currency
struct StatementFormatTests {
    let cal = Fixture.dubai

    func read(_ data: Data, currency: String) throws -> (kind: String, rows: [StatementRow], text: String) {
        let found = try #require(StatementImport.otherFormat(data))
        let text = StatementImport.csvText(found.rows)
        return (found.kind, try StatementImport.read(text, currency: currency, calendar: cal), text)
    }

    @Test func ofxOneWithOpenTags() throws {
        let ofx = """
        OFXHEADER:100
        DATA:OFXSGML
        <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>CAD
        <BANKTRANLIST>
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261003120000[-5:EST]<TRNAMT>-42.10<FITID>1<NAME>Tim Hortons &amp; Co<MEMO>Card 1234
        <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261001<TRNAMT>2500.00<FITID>2<NAME>Payroll
        </BANKTRANLIST>
        <LEDGERBAL><BALAMT>3157.90<DTASOF>20261031
        </STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
        """
        let r = try read(Data(ofx.utf8), currency: "CAD")
        #expect(r.kind == "ofx")
        #expect(r.rows.map(\.amount) == [Money(2500, currency: "CAD"), Money(-42.1, currency: "CAD")])
        #expect(r.rows[1].description == "Tim Hortons & Co Card 1234")
        #expect(r.rows[1].date == cal.date(bySettingHour: 12, minute: 0, second: 0, of: Fixture.date(2026, 10, 3)))
        #expect(StatementImport.currency(in: r.text) == "CAD")
        #expect(StatementImport.balances(in: r.text, currency: "CAD", calendar: cal)?.closing == Money(3157.9, currency: "CAD"))
    }

    @Test func camtWithANamespacePrefix() throws {
        let camt = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ns:Document xmlns:ns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02"><ns:BkToCstmrStmt><ns:Stmt>
        <ns:Bal><ns:Tp><ns:CdOrPrtry><ns:Cd>OPBD</ns:Cd></ns:CdOrPrtry></ns:Tp><ns:Amt Ccy="EUR">1000.00</ns:Amt><ns:CdtDbtInd>CRDT</ns:CdtDbtInd></ns:Bal>
        <ns:Bal><ns:Tp><ns:CdOrPrtry><ns:Cd>CLBD</ns:Cd></ns:CdOrPrtry></ns:Tp><ns:Amt Ccy="EUR">912.50</ns:Amt><ns:CdtDbtInd>CRDT</ns:CdtDbtInd></ns:Bal>
        <ns:Ntry><ns:Amt Ccy="EUR">87.50</ns:Amt><ns:CdtDbtInd>DBIT</ns:CdtDbtInd>
          <ns:BookgDt><ns:Dt>2026-10-02</ns:Dt></ns:BookgDt><ns:ValDt><ns:Dt>2026-10-03</ns:Dt></ns:ValDt>
          <ns:NtryDtls><ns:TxDtls><ns:RltdPties><ns:Cdtr><ns:Nm>Stadtwerke</ns:Nm></ns:Cdtr></ns:RltdPties>
          <ns:RmtInf><ns:Ustrd>Strom Oktober</ns:Ustrd></ns:RmtInf></ns:TxDtls></ns:NtryDtls></ns:Ntry>
        </ns:Stmt></ns:BkToCstmrStmt></ns:Document>
        """
        let r = try read(Data(camt.utf8), currency: "EUR")
        #expect(r.kind == "camt")
        #expect(r.rows.map(\.amount) == [Money(-87.5, currency: "EUR")])
        #expect(r.rows[0].description == "Stadtwerke Strom Oktober")
        #expect(r.rows[0].date == cal.date(bySettingHour: 12, minute: 0, second: 0, of: Fixture.date(2026, 10, 2)))
        let balances = StatementImport.balances(in: r.text, currency: "EUR", calendar: cal)
        #expect(balances?.opening == Money(1000, currency: "EUR") && balances?.closing == Money(912.5, currency: "EUR"))
    }

    /// A workbook as Excel writes it: shared strings, a date style, deflated parts
    @Test func excelFirstSheetWithDatesAndSharedStrings() throws {
        let files: [(String, String)] = [
            ("xl/workbook.xml", #"<workbook><sheets><sheet name="Statement" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", #"<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>"#),
            ("xl/sharedStrings.xml", #"<sst><si><t>Date</t></si><si><t>Details</t></si><si><t>Debit</t></si><si><t>Credit</t></si><si><t>Balance</t></si><si><r><t>Carre</t></r><r><t>four</t></r></si><si><t>Salary</t></si></sst>"#),
            ("xl/styles.xml", #"<styleSheet><numFmts><numFmt numFmtId="164" formatCode="dd/mm/yyyy"/></numFmts><cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="164"/></cellXfs></styleSheet>"#),
            ("xl/worksheets/sheet1.xml", """
             <worksheet><sheetData>
             <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c><c r="D1" t="s"><v>3</v></c><c r="E1" t="s"><v>4</v></c></row>
             <row r="2"><c r="A2" s="1"><v>46296</v></c><c r="B2" t="s"><v>6</v></c><c r="D2"><v>5000</v></c><c r="E2"><v>5000</v></c></row>
             <row r="3"><c r="A3" s="1"><v>46297</v></c><c r="B3" t="s"><v>5</v></c><c r="C3"><v>120.75</v></c><c r="E3"><v>4879.25</v></c></row>
             </sheetData></worksheet>
             """),
        ]
        let r = try read(Self.zip(files), currency: "SAR")
        #expect(r.kind == "xlsx")
        #expect(r.rows.map(\.amount) == [Money(5000, currency: "SAR"), Money(-120.75, currency: "SAR")])
        #expect(r.rows[1].description == "Carrefour")
        #expect(r.rows[0].date == cal.date(bySettingHour: 12, minute: 0, second: 0, of: Fixture.date(2026, 10, 1)))
        #expect(r.rows[1].verdict == .verified)
    }

    @Test func otherFilesAreLeftAlone() {
        #expect(StatementImport.otherFormat(Data("Date,Description,Amount\n01/10/2026,Shop,-5".utf8)) == nil)
        #expect(StatementImport.otherFormat(Data([0x50, 0x4B, 0x03, 0x04, 0, 0])) == nil)
    }

    /// A small zip writer for the test: each part deflated, as Excel does
    static func zip(_ files: [(String, String)]) -> Data {
        var out = Data(), central = Data()
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16 & 0xFFFF) }
        for (name, text) in files {
            let raw = [UInt8](text.utf8)
            var packed = [UInt8](repeating: 0, count: raw.count + 1024)
            let n = compression_encode_buffer(&packed, packed.count, raw, raw.count, nil, COMPRESSION_ZLIB)
            let body = Array(packed.prefix(n))
            let offset = out.count
            let nameBytes = [UInt8](name.utf8)
            out.append(contentsOf: le32(0x04034B50) + le16(20) + le16(0) + le16(8) + le16(0) + le16(0) + le32(0)
                       + le32(body.count) + le32(raw.count) + le16(nameBytes.count) + le16(0) + nameBytes + body)
            central.append(contentsOf: le32(0x02014B50) + le16(20) + le16(20) + le16(0) + le16(8) + le16(0) + le16(0) + le32(0)
                           + le32(body.count) + le32(raw.count) + le16(nameBytes.count) + le16(0) + le16(0) + le16(0) + le16(0)
                           + le32(0) + le32(offset) + nameBytes)
        }
        let start = out.count
        out.append(central)
        out.append(contentsOf: le32(0x06054B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
                   + le32(central.count) + le32(start) + le16(0))
        return out
    }
}
