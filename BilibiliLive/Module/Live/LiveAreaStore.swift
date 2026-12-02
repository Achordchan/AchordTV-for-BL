//
//  LiveAreaStore.swift
//  BilibiliLive
//
//  直播分区树（父分区 → 子分区），来自 room/v1/Area/getList。
//  上次拿到的树存在本地，启动时先用它（没有就用内置的父分区表），本次启动首次用到时再从接口刷新一次。
//

import Foundation

struct LiveParentArea: Codable, Equatable {
    let id: Int
    let name: String
    let subAreas: [LiveSubArea]
}

struct LiveSubArea: Codable, Equatable {
    let id: Int
    let name: String
}

@MainActor
final class LiveAreaStore {
    static let shared = LiveAreaStore()
    /// 从接口拿到新的分区树后发出（主线程）
    static let didUpdateNotification = Notification.Name("LiveAreaStore.didUpdate")

    /// 接口拿不到、本地也没有缓存时用的父分区（没有子分区）
    static let fallbackAreas: [LiveParentArea] = [
        (1, "娱乐"), (9, "虚拟主播"), (2, "网游"), (3, "手游"), (6, "单机"),
        (10, "生活"), (5, "电台"), (11, "知识"), (13, "赛事"),
    ].map { LiveParentArea(id: $0.0, name: $0.1, subAreas: []) }

    @UserDefaultCodable("Live.areaTree", defaultValue: [])
    private var cachedAreas: [LiveParentArea]

    /// 当前可用的分区树：本次启动拿到的 > 本地缓存 > 内置父分区
    private(set) var areas: [LiveParentArea]
    /// 本次启动是否已从接口拿到分区树
    private(set) var isFresh = false
    private var loadTask: Task<Void, Never>?

    private init() {
        areas = LiveAreaStore.fallbackAreas
        let cached = cachedAreas
        if !cached.isEmpty {
            areas = cached
        }
    }

    func subAreas(of parentID: Int) -> [LiveSubArea] {
        areas.first { $0.id == parentID }?.subAreas ?? []
    }

    /// 本次启动还没拿到分区树时从接口拉取；并发调用共用同一个请求，失败时保留现有的树，下次调用再试
    func load() async {
        if isFresh { return }
        if let loadTask {
            await loadTask.value
            return
        }
        let task = Task {
            do {
                let fresh = try await WebRequest.requestLiveAreaTree()
                if fresh.isEmpty {
                    Logger.warn("[live] 分区树为空")
                } else {
                    areas = fresh
                    cachedAreas = fresh
                    isFresh = true
                    NotificationCenter.default.post(name: Self.didUpdateNotification, object: self)
                }
            } catch {
                Logger.warn("[live] 分区树获取失败: \(error)")
            }
            loadTask = nil
        }
        loadTask = task
        await task.value
    }
}

// MARK: - Request

extension WebRequest.EndPoint {
    static let liveAreaList = "https://api.live.bilibili.com/room/v1/Area/getList"
}

extension WebRequest {
    /// 分区树。父分区 id 是数字，子分区 id 是字符串（如 "86"），两种都按整数解析；
    /// 单个分区解析失败只跳过它，没有子分区的父分区不要（列不出可选的子分区，接口异常时也容易混进来）
    static func requestLiveAreaTree() async throws -> [LiveParentArea] {
        let resp: [Lossy<LiveAreaListResponseItem>] = try await request(url: EndPoint.liveAreaList)
        return resp.compactMap(\.value).compactMap { parent in
            let subAreas = (parent.list ?? []).compactMap(\.value).map {
                LiveSubArea(id: $0.id.value, name: $0.name)
            }
            guard parent.id.value > 0, !parent.name.isEmpty, !subAreas.isEmpty else { return nil }
            return LiveParentArea(id: parent.id.value, name: parent.name, subAreas: subAreas)
        }
    }
}

private struct LiveAreaListResponseItem: Decodable {
    struct SubArea: Decodable {
        let id: FlexibleInt
        let name: String
    }

    let id: FlexibleInt
    let name: String
    let list: [Lossy<SubArea>]?
}

/// 单条解析失败时为 nil，不影响同一数组里的其他条目
private struct Lossy<Item: Decodable>: Decodable {
    let value: Item?

    init(from decoder: Decoder) throws {
        value = try? Item(from: decoder)
    }
}

/// 数字或数字字符串都解析成整数
private struct FlexibleInt: Decodable {
    let value: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
        } else if let string = try? container.decode(String.self), let int = Int(string) {
            value = int
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "不是整数")
        }
    }
}
