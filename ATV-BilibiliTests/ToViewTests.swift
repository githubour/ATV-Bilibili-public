//
//  ToViewTests.swift
//  ATV-BilibiliTests
//
//  稍后再看列表解码。接口仍会带 progress/pages 等客户端已不用的字段，
//  模型不声明这些键，解码必须照常成功。
//

@testable import ATV_Bilibili
import XCTest

final class ToViewTests: XCTestCase {
    private let decoder = JSONDecoder()

    /// 服务端仍下发 progress/pages，模型忽略后其余字段要正常解出
    func test_decodesListIgnoringUnusedFields() throws {
        let json = #"""
        {"list":[{"title":"多P","cid":101,"aid":42,
                  "owner":{"mid":7,"name":"UP","face":null},
                  "pic":"https://i0.hdslb.com/a.jpg","pubdate":1700000000,
                  "duration":1200,"progress":290,
                  "pages":[{"cid":100,"duration":900},{"cid":101,"duration":300}],
                  "stat":{"view":10,"danmaku":2}}]}
        """#
        struct Resp: Codable { let list: [ToViewData] }
        let resp = try decoder.decode(Resp.self, from: Data(json.utf8))
        let item = try XCTUnwrap(resp.list.first)
        XCTAssertEqual(item.aid, 42)
        XCTAssertEqual(item.cid, 101)
        XCTAssertEqual(item.title, "多P")
        XCTAssertEqual(item.ownerName, "UP")
        XCTAssertEqual(item.durationString, "20:00")
        XCTAssertEqual(item.overlay?.rightItems.first?.text, "20:00")
    }

    /// 缺 progress / pages / stat 的老响应仍要能解码（否则整页拉不出来）
    func test_decodesWithoutOptionalFields() throws {
        let json = #"""
        {"title":"单P","cid":100,"aid":42,
         "owner":{"mid":7,"name":"UP","face":null},
         "pic":null,"pubdate":1700000000,"duration":600}
        """#
        let item = try decoder.decode(ToViewData.self, from: Data(json.utf8))
        XCTAssertEqual(item.aid, 42)
        XCTAssertEqual(item.durationString, "10:00")
        XCTAssertEqual(item.overlay?.rightItems.first?.text, "10:00")
    }
}
