import Foundation
import Testing
@testable import Newhome

/// 2007 年以前的 Word、Excel、PowerPoint。样本是真的 Office 存出来的，在 Tests/Old
struct OldFileTests {
    private func sample(_ n: String) throws -> Data { try Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Old/" + n)) }

    @Test func 老Word读得出() throws {
        let t = try #require(FileText.text(try sample("a.doc"), name: "合同.doc"))
        let rows = t.components(separatedBy: "\n")
        #expect(rows.prefix(6) == ["租房合同", "甲方：小树，租金 5000 元 “café”", "见 官网 说明", "品名\t数量\t备注", "牛奶\t\t第一行 第二行", "\t2"])      // 链接的代码不要；空格子还占着位置；格子里换的行不拆开那一排
        #expect(rows.contains("软回车前") && rows.contains("软回车后") && rows.contains("租金六千") && !t.contains("五千"))      // 修订里删掉的不要
        #expect(t.contains("😀 end") && rows.last == "旁边的框" && !t.contains("页眉的字"))
        #expect(FileText.text(try sample("b.doc"), name: "b.wps") == "Plain English only.\nSecond line — dash “q” €5")      // 一个字节一个字的那种
        #expect(FileText.text(try sample("lock.doc"), name: "加密.doc") == nil)
    }

    @Test func 老Excel读得出() throws {
        let t = try #require(FileText.text(try sample("a.xls"), name: "账.xls")), sheets = t.components(separatedBy: "\n\n")
        #expect(sheets.count == 3 && sheets[0] == "工作表 1「藏着」\n隐藏的")
        #expect(sheets[1].components(separatedBy: "\n") == ["工作表 2「十二月」", "日期\t项目\t钱\t\t空一列", "2025-12-23\t房租 水电\t5000.5", "2025-12-23 12:00\tcafé\t-12\t\tTRUE", "\t合计\t4988.5\t共合计\t#DIV/0!", "9:00\t\t0.15\t123456789012"])
        let long = sheets[2].components(separatedBy: "\n").dropFirst()      // 字很多，共用的那张表断成好几条：接得上
        #expect(long.count == 70 && long.enumerated().allSatisfy { i, l in l.hasPrefix("第\(i + 1)行" + String(repeating: "长一点的字", count: 8) + "ascii only text \(i + 1)\tonly ascii here number \(i + 1) ") })
        #expect(long.first?.hasSuffix("\t粗体普通") == true)
        #expect(FileText.text(try sample("lock.xls"), name: "加密.xls") == nil)
    }

    @Test func 老PPT照放的先后读() throws {
        #expect(FileText.text(try sample("a.ppt"), name: "汇报.ppt") == "第 1 页\n第三页\n\n第 2 页\n年终汇报\n小树\n2026\n\n第 3 页\nPlain title\n第一点\n第二点\n旁边的文本框\n甲\n乙\n丙")
    }

    @Test func 坏的老文件不闪退() throws {
        for n in ["a.doc", "a.xls", "a.ppt"] {
            let d = try sample(n)
            for cut in [600, 4096, d.count / 2, d.count - 700] { _ = FileText.old(d.prefix(cut)) }
            var bad = [UInt8](d), r = SystemRandomNumberGenerator()
            for _ in 0..<12 {
                for _ in 0..<60 { bad[Int.random(in: 512..<bad.count, using: &r)] = UInt8.random(in: 0...255, using: &r) }
                _ = FileText.old(Data(bad))
            }
            for i in 30..<512 { bad[i] = UInt8.random(in: 0...255, using: &r) }
            _ = FileText.old(Data(bad))
        }
    }

    @Test func 看里面不看后缀() {
        let page = "<html><body><table>\n <tr>\n  <th>日期</th>\n  <th>金额</th>\n  <th>备注</th>\n </tr>\n <tr>\n  <td>12-23</td>\n  <td></td>\n  <td><p>早饭</p><p>午饭</p></td>\n </tr>\n</table></body></html>"
        #expect(FileText.text(Data(page.utf8), name: "流水.xls") == "日期\t金额\t备注\n12-23\t\t早饭 午饭")      // 银行、网店导出的「.xls」常常是网页
        #expect(FileText.text(Data("日期\t金额\n12-23\t8".utf8), name: "流水.xls") == "日期\t金额\n12-23\t8")
        #expect(FileText.text(Data("{\\rtf1\\ansi hello}".utf8), name: "信.doc") == "hello")
        #expect(FileText.marked("流水.XLS") && !FileText.marked("流水.xlsx"))
        let sheet = "<?xml version=\"1.0\"?><Workbook><Worksheet><Table><Row><Cell><Data>甲</Data></Cell><Cell/><Cell><Data>3</Data></Cell></Row></Table></Worksheet></Workbook>"
        #expect(FileText.text(Data(sheet.utf8), name: "表.xls") == "甲\t\t3")
        #expect(FileText.text(Data("<Workbook><Row><Cell><Data>甲</Data></Cell></Row><Row><Cell><Data>乙</Data></Cell></Row></Workbook>".utf8), name: "表.xls") == "甲\n乙")
    }

    @Test func 网页里的表格一排一行() {
        let html = "<main><p>价目</p><table><tr><th>品名</th><th>大</th><th>小</th></tr>\n<tr>\n<td>拿铁</td>\n<td></td>\n<td>18</td>\n</tr></table><p>完</p></main>"
        #expect(Net.plain(html).text == "价目\n\n品名 | 大 | 小\n拿铁 | | 18\n完")
        let old = "<table><tr><td>栏目</td><td><p>第一段" + String(repeating: "字", count: 300) + "</p><p>第二段</p></td></tr></table>"
        #expect(Net.plain(old).text.hasSuffix("\n第二段"))      // 拿表格排版的老网页：里面的段落还分着
    }
}
