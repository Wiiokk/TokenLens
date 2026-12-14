import Foundation

struct DeepSeekBalance: Decodable, Sendable {
    struct Info: Decodable, Sendable {
        let currency: String
        let total_balance: String
        let granted_balance: String
        let topped_up_balance: String

        var currencySymbol: String {
            switch currency {
            case "CNY": "¥"
            case "USD": "$"
            default: ""
            }
        }
    }

    let is_available: Bool
    let balance_infos: [Info]

    /// Accept each currency separately. Unknown currencies keep the code returned by the provider.
    static func parse(_ data: Data, status: Int?) throws -> Self {
        guard let status, status == 200 else {
            let message = switch status {
            case 401: tr("API Key 无效（401）")
            case 403: tr("账户无权查询余额（403）")
            case 429: tr("查询过于频繁，请稍后重试（429）")
            case .some(let code): tr("余额查询失败（HTTP ") + String(code) + "）"
            case .none: tr("未收到有效的余额查询响应")
            }
            throw BalanceError(message: message)
        }
        guard let balance = try? JSONDecoder().decode(Self.self, from: data),
              Set(balance.balance_infos.map(\.currency)).count == balance.balance_infos.count,
              balance.balance_infos.allSatisfy({ info in
                  !info.currency.isEmpty && [info.total_balance, info.granted_balance, info.topped_up_balance].allSatisfy { Double($0)?.isFinite == true }
              }) else { throw BalanceError(message: tr("额度接口返回的余额数据无法读取")) }
        return balance
    }

    struct BalanceError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
