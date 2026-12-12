//
//  WebRequest+Auth.swift
//  ATV-Bilibili
//
//  登录 / 扫码 / token 刷新（原 ApiRequest 的认证域函数，随 F1 双栈合并迁入）。
//  传输统一走 WebRequest.requestData 的 .appKey 签名策略。
//

import Alamofire
import Foundation

// MARK: - Auth

extension WebRequest {
    enum LoginState {
        case success(token: LoginToken, cookies: [HTTPCookie])
        case fail
        case expire
        case waiting
    }

    static func requestLoginQR() async throws -> LoginQR {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try await request(method: .post, url: EndPoint.loginQR, decoder: decoder, signing: .appKey, auth: false)
    }

    /// 轮询扫码结果。86038 = 二维码过期，86039 = 等待扫码
    static func verifyLoginQR(code: String) async -> LoginState {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            var res: LoginResp = try await request(method: .post,
                                                   url: EndPoint.verifyQR,
                                                   parameters: ["auth_code": code],
                                                   decoder: decoder,
                                                   signing: .appKey,
                                                   auth: false)
            res.tokenInfo.expireDate = Date().addingTimeInterval(TimeInterval(res.tokenInfo.expiresIn))
            let cookies = res.cookieInfo.toCookies()
            CookieHandler.shared.saveCookie(list: cookies, syncWithAccount: false)
            return .success(token: res.tokenInfo, cookies: cookies)
        } catch let error as RequestError {
            if case let .statusFail(code, _) = error {
                switch code {
                case 86038: return .expire
                case 86039: return .waiting
                default: break
                }
            }
            Logger.warn("[auth] verifyLoginQR fail: \(error)")
            return .fail
        } catch {
            Logger.warn("[auth] verifyLoginQR fail: \(error)")
            return .fail
        }
    }

    /// 移除当前活动账号；返回值表示是否还有其他账号剩余（原 ApiRequest.logout）
    @discardableResult
    static func removeActiveAccount() -> Bool {
        guard let account = AccountManager.shared.activeAccount else { return false }
        return AccountManager.shared.removeAccount(account)
    }

    /// 同一 mid 的 refresh 只跑一次；并发请求同时收到 -101 时复用同一个 Task
    private struct RefreshEntry {
        let id: UUID
        let task: Task<Bool, Never>
    }

    private static let refreshLock = NSLock()
    private static var refreshEntries: [Int: RefreshEntry] = [:]

    private static func withRefreshLock<T>(_ body: () -> T) -> T {
        refreshLock.lock()
        defer { refreshLock.unlock() }
        return body()
    }

    /// 刷新当前活动账号的 token；同一 mid 并发调用共享一个 Task。
    /// 返回是否刷新成功，供 -101 的请求决定是否重试。
    @discardableResult
    static func refreshToken() async -> Bool {
        // 不再 AF.cancelAllRequests()：它会连带取消默认会话上所有在途业务请求（推荐流等），
        // 用户视角是「页面加载集体失败」；过期 token 的在途请求让它们自己走各自的结果路径。
        guard let account = AccountManager.shared.activeAccount else { return false }
        let mid = account.profile.mid
        let entry: RefreshEntry = withRefreshLock {
            if let existing = refreshEntries[mid] { return existing }
            let id = UUID()
            let task = Task { await performRefresh(account: account) }
            let newEntry = RefreshEntry(id: id, task: task)
            refreshEntries[mid] = newEntry
            return newEntry
        }
        let result = await entry.task.value
        withRefreshLock {
            if refreshEntries[mid]?.id == entry.id {
                refreshEntries[mid] = nil
            }
        }
        return result
    }

    private static func performRefresh(account: AccountManager.Account) async -> Bool {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            var res: LoginResp = try await request(method: .post,
                                                   url: EndPoint.refresh,
                                                   parameters: ["refresh_token": account.token.refreshToken],
                                                   decoder: decoder,
                                                   signing: .appKey,
                                                   recoverAuth: false,
                                                   accountOverride: account)
            res.tokenInfo.expireDate = Date().addingTimeInterval(TimeInterval(res.tokenInfo.expiresIn))
            let cookies = res.cookieInfo.toCookies()
            // 按发起刷新的 mid 写回：刷新期间用户可能已切到另一个账号
            AccountManager.shared.updateStoredAccountToken(mid: account.profile.mid,
                                                           token: res.tokenInfo,
                                                           cookies: cookies)
            CookieHandler.shared.updateAccountCookies(mid: account.profile.mid, cookies: cookies)
            return true
        } catch {
            Logger.warn("[auth] refreshToken fail: \(error)")
            return false
        }
    }
}
