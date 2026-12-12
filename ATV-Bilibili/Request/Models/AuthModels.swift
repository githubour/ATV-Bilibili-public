//
//  AuthModels.swift
//  ATV-Bilibili
//
//  登录 / 扫码相关 Codable 模型（随 F1 双栈合并迁入，纯移动零语义）。
//

import Foundation

struct LoginToken: Codable, Equatable {
    let mid: Int
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    var expireDate: Date?
}

struct LoginQR: Codable {
    let authCode: String
    let url: String
}

struct LoginResp: Codable {
    struct CookieInfo: Codable {
        let domains: [String]
        let cookies: [Cookie]
        func toCookies() -> [HTTPCookie] {
            domains.map { domain in
                cookies.compactMap { $0.toCookie(domain: domain) }
            }.reduce([], +)
        }
    }

    struct Cookie: Codable {
        let name: String
        let value: String
        let httpOnly: Int
        let expires: Int

        func toCookie(domain: String) -> HTTPCookie? {
            HTTPCookie(properties: [.domain: domain,
                                    .name: name,
                                    .value: value,
                                    .expires: Date(timeIntervalSince1970: TimeInterval(expires)),
                                    HTTPCookiePropertyKey("HttpOnly"): httpOnly,
                                    .path: ""])
        }
    }

    var tokenInfo: LoginToken
    let cookieInfo: CookieInfo
}
