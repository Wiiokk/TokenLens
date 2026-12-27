# Skydive 用量接口

这个实验接口读取 Mac 上 OpenAI Skydive 的任务元数据。只有显式调用才会运行，不联网、不启动主界面、不写入用量总账。它不申请录屏、麦克风或辅助功能权限。

## 调用

在包含此接口的 Token Lens 源码目录中执行以下命令。

```sh
swift build
"$(swift build --show-bin-path)/TokenLens" --skydive-usage
```

标准输出是一份 JSON。下面的示例使用虚构数据。一共 3 个任务，其中 1 个缺少有效结束时间，其余两个任务的时间区间合并后覆盖 75 秒。

```json
{
  "schemaVersion": 1,
  "source": "skydive",
  "status": "ready",
  "stores": [
    {
      "status": "ready",
      "activity": {
        "taskCount": 3,
        "incompleteTaskCount": 1,
        "commandCount": 14,
        "taskSpanMilliseconds": 75000
      },
      "tokens": null,
      "credits": null
    }
  ]
}
```

| 字段 | 约定 |
| --- | --- |
| `schemaVersion` | Token Lens 输出协议的版本，独立于 Skydive 本机数据库版本。 |
| `status` | `ready` 表示所有发现的库都已读取成功。`notFound` 表示没有发现任务库，`partial` 表示只读到部分库，`unavailable` 表示没有可用结果。 |
| `stores` | 每个记录库单列。数组下标仅在本次读取中有意义。输出不含路径、账号、任务 ID 或正文。 |
| `stores[].status` | `ready`、`busy`、`unsupported` 或 `unavailable`。未成功读取时 `activity` 为 `null`。 |
| `taskCount`、`incompleteTaskCount` | 可见任务总数，以及起止时间缺失或无效的任务数。未结束任务不外推时长。 |
| `taskSpanMilliseconds` | 同一库中有效区间的并集。没有有效区间时该字段缺省。暂停可能包含在区间内，后台监听可能发生在区间外。 |
| `commandCount` | 当前可见的 `command` 历史记录数。结果回传和推理事件不增加指令数。历史记录可能过期，不能将相邻快照直接累加。 |
| `tokens`、`credits` | 仅用于可验证的 Skydive 独立计量。缺失时明确返回 `null`，零仅用于实测零值。 |

退出码为 0 时所有库都已读取成功。退出码 2 时请检查 JSON 中的状态，勿把缺失数据归零。退出码 64 表示参数错误，1 表示输出失败。

## 接入边界

- 当前支持本机任务库结构版本 4。仅查找 `~/Library/Application Support/com.openai.sky.dive/Tasks` 及其直接子目录中的 `primary.sqlite3`。只提取任务起止时间和指令数量，不解密历史记录。
- [Skydive 官方说明](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)提到后台监听也会消耗共享额度。任务跨度无法直接确定计费秒数。[积分费率](https://help.openai.com/en/articles/12642688-chatgpt-rate-card-for-plus-pro-and-business)也不能反推 Token 数。
- [Codex App Server](https://learn.chatgpt.com/docs/app-server) 的 `account/usage/read` 能提供账号活动摘要。需要可验证的线程关联才能使用[按线程返回的用量](https://github.com/openai/codex/blob/main/codex-rs/app-server-protocol/src/protocol/v2/account.rs)。请勿依据时间相近、名称相似或当天占比归属消耗。
- `SkydiveUsageReader.read(root:measurement:)` 接收一个可选的计量适配器。仅在库可读时调用。未来适配器须先核对本机库与官方来源的对应关系，返回一个明确时间段内可归属的 `SkydiveMeasurement`。有计量值时 JSON 另含 ISO 8601 格式的 `measurementStart` 和 `measurementEnd`。当前命令行没有启用计量适配器。
- 接入总账前应复核账号与重置窗口、按稳定的响应标识与 Codex 去重，并区分累计值和增量。日用量占比、同期共享池变化和估算消费必须与实扣值分开。

## 回归测试

```sh
./test.sh --filter 'Skydive|SharedQuotaForecast'
```
