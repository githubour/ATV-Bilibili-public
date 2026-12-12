//
//  WebRequest.swift
//  ATV-Bilibili
//
//  Created by yicheng on 2021/4/29.
//

import Alamofire
import Foundation
import SwiftProtobuf

/// tvOS 27.2 会对同一 task 重复投递 metrics：第一次之后任务已被 Alamofire 移除，
/// 第二次会命中 RequestTaskMap 的 fatal（no events corresponding to task）。
/// App 不使用 Alamofire 的 metrics，这里只放行每个 task 的第一次回调。
final class SingleMetricsSessionDelegate: SessionDelegate {
    private let lock = NSLock()
    private var seen: [Int: Date] = [:]

    override func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock()
        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 60 }
        let isFirst = seen[task.taskIdentifier] == nil
        if isFirst { seen[task.taskIdentifier] = now }
        lock.unlock()
        guard isFirst else { return }
        super.urlSession(session, task: task, didFinishCollecting: metrics)
    }
}

/// 给 `AF.request` 的调用点用的默认会话（保留 URLSession 默认 Cookie 行为）。
enum MetricsSafeSession {
    static let `default`: Session = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        return Session(configuration: config, delegate: SingleMetricsSessionDelegate())
    }()
}

enum RequestError: Error {
    case networkFail
    case statusFail(code: Int, message: String)
    case decodeFail(message: String)
}

extension RequestError: LocalizedError {
    /// 面向用户的错误描述：把 B 站常见业务码翻成可读文案，其余回落到服务端 message
    var errorDescription: String? {
        switch self {
        case .networkFail:
            return "网络连接失败，请稍后再试"
        case let .statusFail(code, message):
            switch code {
            case -101, -111: return "登录状态已失效，请重新登录"
            case -412: return "请求被风控拦截，请稍后再试"
            case -509: return "操作太频繁，请稍后再试"
            default: return message.isEmpty ? "请求失败（错误码 \(code)）" : message
            }
        case let .decodeFail(message):
            return "数据解析失败：\(message)"
        }
    }
}

enum ValidationError: Error {
    case argumentInvalid(message: String)
}

struct PlayURLRequestOptions: Hashable {
    let qn: Int
    let fnval: Int
    let enableFourK: Bool
    let supportMultiAudio: Bool

    static let regular = PlayURLRequestOptions(qn: 127,
                                               fnval: 976,
                                               enableFourK: true,
                                               supportMultiAudio: true)
    static let featuredPreview = PlayURLRequestOptions(qn: 64,
                                                       fnval: 16,
                                                       enableFourK: false,
                                                       supportMultiAudio: false)
}

enum NoCookieSession {
    static let session: Session = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        return Session(configuration: config, delegate: SingleMetricsSessionDelegate())
    }()
}

/// 常规请求会话。Cookie 不交给 URLSession 的共享存储，而是由 WebRequest
/// 按「请求创建时快照的账号」显式注入 Cookie 头 —— 切号只影响之后的新请求，
/// 已在途请求持有创建时的 Cookie 快照，多账号并存不会串扰。
enum BLSession {
    static let `default`: Session = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        return Session(configuration: config, delegate: SingleMetricsSessionDelegate())
    }()
}

extension WebRequest {
    /// 主传输会话：不走 Alamofire，绕开 tvOS 27.2 的 metrics/RequestTaskMap 崩溃。
    static let urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()
}

/// 请求签名策略：B 站两族接口的真实差异只有签名方式，
/// 传输、会话、Cookie 注入与 -101/-352 处理全部共用同一个核心。
enum RequestSigning {
    /// Web 接口：WBI 签名；默认带 UA/Referer，非 GET 带 CSRF。
    case wbi
    /// App 接口：appkey + appsec MD5 签名。
    case appKey
}

enum WebRequest {
    enum EndPoint {
        static let logout = "https://passport.bilibili.com/login/exit/v2"
        static let info = "https://api.bilibili.com/x/web-interface/view"
        static let fav = "https://api.bilibili.com/x/v3/fav/resource/list"
        static let favList = "https://api.bilibili.com/x/v3/fav/folder/created/list-all"
        static let favFolderCollectedList = "https://api.bilibili.com/x/v3/fav/folder/collected/list"
        static let favSeason = "https://api.bilibili.com/x/space/fav/season/list"
        static let heartbeat = "https://api.bilibili.com/x/click-interface/web/heartbeat"
        static let history = "https://api.bilibili.com/x/v2/history"
        static let webBangumiSeason = "https://api.bilibili.com/pgc/view/web/season"
        static let like = "https://api.bilibili.com/x/web-interface/archive/like"
        static let likeStatus = "https://api.bilibili.com/x/web-interface/archive/has/like"
        static let coin = "https://api.bilibili.com/x/web-interface/coin/add"
        static let playerInfo = "https://api.bilibili.com/x/player/wbi/v2"
        static let playUrl = "https://api.bilibili.com/x/player/wbi/playurl"
        static let pcgPlayUrl = "https://api.bilibili.com/pgc/player/web/playurl"
        static let bangumiSeason = "https://bangumi.bilibili.com/view/web_api/season"
        static let userEpisodeInfo = "https://api.bilibili.com/pgc/season/episode/web/info"
        static let danmakuWebView = "https://api.bilibili.com/x/v2/dm/web/view"
        static let danmakuList = "https://api.bilibili.com/x/v2/dm/list/seg.so"

        static let homePage = "https://www.bilibili.com"
        static let viewDetail = "https://api.bilibili.com/x/web-interface/view/detail"
        static let coins = "https://api.bilibili.com/x/web-interface/archive/coins"
        static let accountExp = "https://www.bilibili.com/plus/account/exp.php"
        static let favResourceDeal = "https://api.bilibili.com/x/v3/fav/resource/deal"
        static let favFavoured = "https://api.bilibili.com/x/v2/fav/video/favoured"
        static let reply = "https://api.bilibili.com/x/v2/reply"
        static let playerPagelist = "https://api.bilibili.com/x/player/pagelist"
        static let relationModify = "https://api.bilibili.com/x/relation/modify"
        static let spaceAccInfo = "https://api.bilibili.com/x/space/wbi/acc/info"
        static let spaceAccRelation = "https://api.bilibili.com/x/space/wbi/acc/relation"
        // UP 空间内搜索：仅返回该 UP 主名下稿件（WBI 由 WebRequest 自动签名）
        static let spaceArcSearch = "https://api.bilibili.com/x/space/wbi/arc/search"
        // UP 空间合集：旧版 /x/polymer/space/seasons_archives_list 已返回 HTML 错误页，必须走 web-space
        static let spaceSeasonsList = "https://api.bilibili.com/x/polymer/web-space/seasons_series_list"
        static let spaceSeasonArchives = "https://api.bilibili.com/x/polymer/web-space/seasons_archives_list"
        static let nav = "https://api.bilibili.com/x/web-interface/nav"

        // —— 以下收归自各功能页散落的 WebRequest.EndPoint extension ——
        // 稍后再看(ToView)
        static let toViewList = "https://api.bilibili.com/x/v2/history/toview"
        static let toViewDel = "https://api.bilibili.com/x/v2/history/toview/del"
        static let toViewAdd = "https://api.bilibili.com/x/v2/history/toview/add"
        static let toViewClear = "https://api.bilibili.com/x/v2/history/toview/clear"
        // 关注 UP(FollowUps) / 动态流(FollowsGrid)
        static let followings = "https://api.bilibili.com/x/relation/followings"
        static let dynamicFeed = "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all"
        // 搜索(Search)
        static let searchAll = "https://api.bilibili.com/x/web-interface/search/all/v2"
        static let searchSuggest = "https://api.bilibili.com/x/web-interface/suggest"
        static let searchTrending = "https://app.bilibili.com/x/v2/search/trending/ranking"
        // 追番(FollowBangumi) / 每周观看(WeeklyWatch) / 排行榜(Ranking)
        static let followBangumiList = "https://api.bilibili.com/x/space/bangumi/follow/list"
        static let popularSeriesList = "https://api.bilibili.com/x/web-interface/popular/series/list"
        static let popularSeriesOne = "https://api.bilibili.com/x/web-interface/popular/series/one"
        static let rank = "https://api.bilibili.com/x/web-interface/ranking/v2"
        static let seasonRank = "https://api.bilibili.com/pgc/web/rank/list"
        // 弹幕屏蔽词(VideoDanmakuFilter) / AI 总结(AISummaryPlugin)
        static let danmakuFilter = "https://api.bilibili.com/x/dm/filter/user"
        static let aiConclusion = "https://api.bilibili.com/x/web-interface/view/conclusion/get"

        // —— App 接口端点（原 ApiRequest.EndPoint；签名走 .appKey） ——
        static let loginQR = "https://passport.bilibili.com/x/passport-tv-login/qrcode/auth_code"
        static let verifyQR = "https://passport.bilibili.com/x/passport-tv-login/qrcode/poll"
        static let refresh = "https://passport.bilibili.com/api/v2/oauth2/refresh_token"
        static let feed = "https://app.bilibili.com/x/v2/feed/index"
        // 推荐流不感兴趣反馈(PiliPlus/bili-webos 双源核实): reason_id 1=不感兴趣(当前视频) 4=不想看此UP主
        static let feedDislike = "https://app.bilibili.com/x/feed/dislike"
        static let appSeason = "https://api.bilibili.com/pgc/view/v2/app/season"
        static let dislike = "https://app.biliapi.net/x/v2/view/dislike"
        static let upSpaceArchive = "https://app.bilibili.com/x/v2/space/archive/cursor"
    }

    static func getToken() -> LoginToken? {
        AccountManager.shared.activeAccount?.token
    }

    static func isLogin() -> Bool {
        AccountManager.shared.isLoggedIn
    }

    /// App 接口签名：appkey + appsec MD5（Web 接口用 WBI，不走这里）。
    static func sign(for param: [String: Any]) -> [String: Any] {
        var newParam = param
        newParam["appkey"] = BilibiliCredential.appKey
        newParam["ts"] = "\(Int(Date().timeIntervalSince1970))"
        newParam["local_id"] = "0"
        newParam["mobi_app"] = "iphone"
        newParam["device"] = "pad"
        newParam["device_name"] = "iPad"
        var rawParam = newParam
            .sorted(by: { $0.0 < $1.0 })
            .map({ "\($0.key)=\($0.value)" })
            .joined(separator: "&")
        rawParam.append(BilibiliCredential.appSecret)

        // 与 WBI 签名共用同一套 MD5 实现(WbiCrypto.md5Hex)
        newParam["sign"] = WbiCrypto.md5Hex(rawParam)
        return newParam
    }

    /// 唯一传输核心（async-only）。
    /// - signing: `.wbi` = Web 接口；`.appKey` = App 接口。
    /// - auth: 仅 `.appKey` 生效——带上账号 access_key；Web 接口的登录态走 Cookie。
    /// - recoverAuth: 收到 -101 时先 refresh 再重试一次；refresh 自身必须传 false，避免递归。
    /// - accountOverride: 刷新等后台任务固定使用发起时的账号，不随当前活动账号变化。
    static func requestData(method: HTTPMethod = .get,
                            url: URLConvertible,
                            parameters: Parameters = [:],
                            headers: [String: String]? = nil,
                            encoding: ParameterEncoding = URLEncoding.default,
                            noCookie: Bool = false,
                            signing: RequestSigning = .wbi,
                            auth: Bool = true,
                            recoverAuth: Bool = true,
                            accountOverride: AccountManager.Account? = nil) async throws -> Data
    {
        var didRecoverAuth = false
        while true {
            // 请求创建时一次性快照账号：token 与 Cookie 必须来自同一个 mid，
            // 否则构造期间切号会出现 A 的 access_key 配 B 的 cookie。
            let account = accountOverride ?? AccountManager.shared.activeAccount
            let requestMID = account?.profile.mid
            var parameters = parameters
            if signing == .appKey {
                if auth {
                    parameters["access_key"] = account?.token.accessToken
                }
                parameters = sign(for: parameters)
            } else if method != .get {
                // Web 写接口必须带 CSRF（bili_jct 的两个别名都发，服务端任一都能识别）
                parameters["biliCSRF"] = CookieHandler.shared.csrf()
                parameters["csrf"] = CookieHandler.shared.csrf()
            }

            var afheaders = HTTPHeaders()
            if let headers {
                for (k, v) in headers {
                    afheaders.add(HTTPHeader(name: k, value: v))
                }
            }
            if signing == .wbi {
                if !afheaders.contains(where: { $0.name == "User-Agent" }) {
                    afheaders.add(.userAgent(Keys.userAgent))
                }
                if !afheaders.contains(where: { $0.name == "Referer" }) {
                    afheaders.add(HTTPHeader(name: "Referer", value: Keys.referer))
                }
            }

            // 按快照的 mid 注入 Cookie（noCookie 请求跳过）；写入请求头后即与后续换号解耦
            if !noCookie,
               let resolvedURL = try? url.asURL(),
               let cookieHeader = CookieHandler.shared.cookieHeader(for: resolvedURL, mid: requestMID)
            {
                afheaders.add(HTTPHeader(name: "Cookie", value: cookieHeader))
            }

            var requestURL = url
            var requestParameters = parameters
            if signing == .wbi,
               let signed = await addWbiSign(method: method, url: url, parameters: parameters),
               let signedURL = URL(string: signed)
            {
                requestURL = signedURL
                requestParameters = [:]
            }

            let data: Data
            do {
                var urlRequest = try URLRequest(url: requestURL.asURL())
                urlRequest.httpMethod = method.rawValue
                for header in afheaders {
                    urlRequest.setValue(header.value, forHTTPHeaderField: header.name)
                }
                let encodedRequest = try encoding.encode(urlRequest, with: requestParameters)
                (data, _) = try await Self.urlSession.data(for: encodedRequest)
            } catch {
                Logger.warn("[request] network fail: \(error) url:\(url)")
                throw RequestError.networkFail
            }

            guard let status = APIResponse.status(from: data), status.code != 0 else { return data }

            if status.code == -101 {
                // 与旧 ApiRequest 一致：先 refresh 再重试一次；refresh 失败或缺账号才回登录页
                let canRecover = recoverAuth
                    && !didRecoverAuth
                    && requestMID != nil
                    && AccountManager.shared.activeAccount?.profile.mid == requestMID
                if canRecover,
                   await refreshToken(),
                   AccountManager.shared.activeAccount?.profile.mid == requestMID
                {
                    didRecoverAuth = true
                    continue
                }
                let isActive = await MainActor.run {
                    AccountManager.shared.handleAuthenticationFailure(mid: requestMID)
                }
                if isActive {
                    await MainActor.run { AppDelegate.shared.showLoginForExpiredSession() }
                }
            }
            // 风控校验失败，清掉 wbi 签名缓存下次重新取
            if status.code == -352 {
                Logger.warn("WbiSign error (code=-352), clearing cache. URL: \(url)")
                WbiKeysCache.shared.clear()
            }
            Logger.warn("[request] code:\(status.code) \(status.message) url:\(url)")
            throw RequestError.statusFail(code: status.code, message: status.message)
        }
    }

    /// 请求并把 dataObj 对应的子数据解码为 T
    static func request<T: Decodable>(method: HTTPMethod = .get,
                                      url: URLConvertible,
                                      parameters: Parameters = [:],
                                      headers: [String: String]? = nil,
                                      decoder: JSONDecoder? = nil,
                                      noCookie: Bool = false,
                                      dataObj: String = "data",
                                      signing: RequestSigning = .wbi,
                                      auth: Bool = true,
                                      recoverAuth: Bool = true,
                                      accountOverride: AccountManager.Account? = nil) async throws -> T
    {
        let raw = try await requestData(method: method,
                                        url: url,
                                        parameters: parameters,
                                        headers: headers,
                                        noCookie: noCookie,
                                        signing: signing,
                                        auth: auth,
                                        recoverAuth: recoverAuth,
                                        accountOverride: accountOverride)
        #if DEBUG
            Logger.debug("\(url) response: \(String(data: raw, encoding: .utf8) ?? "")")
        #endif
        let object = try APIResponse.extractDataObject(from: raw, dataObj: dataObj)
        do {
            return try (decoder ?? JSONDecoder()).decode(T.self, from: object)
        } catch {
            Logger.warn("[request] decode fail: \(error) url:\(url)")
            throw RequestError.decodeFail(message: "\(error)")
        }
    }

    /// 只关心请求是否成功，不解析响应体
    static func requestVoid(method: HTTPMethod = .get,
                            url: URLConvertible,
                            parameters: Parameters = [:],
                            headers: [String: String]? = nil,
                            noCookie: Bool = false,
                            signing: RequestSigning = .wbi,
                            auth: Bool = true,
                            recoverAuth: Bool = true) async throws
    {
        _ = try await requestData(method: method,
                                  url: url,
                                  parameters: parameters,
                                  headers: headers,
                                  noCookie: noCookie,
                                  signing: signing,
                                  auth: auth,
                                  recoverAuth: recoverAuth)
    }

    /// protobuf 响应：解码放到后台（热门稿件单段弹幕上千条，主线程解码可感知卡顿）
    static func requestPB<T: SwiftProtobuf.Message>(method: HTTPMethod = .get,
                                                    url: URLConvertible,
                                                    parameters: Parameters = [:],
                                                    headers: [String: String]? = nil,
                                                    noCookie: Bool = false) async throws -> T
    {
        let data = try await requestData(method: method,
                                         url: url,
                                         parameters: parameters,
                                         headers: headers,
                                         noCookie: noCookie)
        do {
            return try await Task.detached(priority: .utility) {
                try T(serializedBytes: data)
            }.value
        } catch {
            Logger.warn("Protobuf parsing error: \(error.localizedDescription)")
            throw RequestError.decodeFail(message: "probobuf decode error: \(error)")
        }
    }

    /// 首页请求只用于让服务端回种匿名 cookie 并回写账号 cookie
    static func requestIndex() {
        Task {
            _ = try? await requestData(url: EndPoint.homePage)
            CookieHandler.shared.backupCookies()
        }
    }
}
