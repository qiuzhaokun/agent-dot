import AppKit
import Foundation
import SwiftUI

/// 鼠标悬停展开列表：
/// - 小球状态下，鼠标从外进入小球时展开；
/// - 展开后鼠标在面板内保持，移出超过 `collapseDelay` 后收起；
/// - 右键菜单打开、拖拽调整尺寸时暂停自动收起；
/// - 手动收起后，鼠标必须先离开小球再重新移入才会再次展开。
final class HoverExpansionController {
    private weak var panel: NSPanel?
    private let isEnabled: () -> Bool
    private let isExpanded: () -> Bool
    private let setExpanded: (Bool) -> Void
    private let isInteractionBlocked: () -> Bool
    private let pollInterval: TimeInterval = 0.15
    private let collapseDelay: TimeInterval = 0.3

    private var timer: Timer?
    private var collapseWorkItem: DispatchWorkItem?
    private var menuObservers: [NSObjectProtocol] = []
    private var isMenuTracking = false
    private var wasInside = false

    init(
        panel: NSPanel,
        isEnabled: @escaping () -> Bool,
        isExpanded: @escaping () -> Bool,
        setExpanded: @escaping (Bool) -> Void,
        isInteractionBlocked: @escaping () -> Bool
    ) {
        self.panel = panel
        self.isEnabled = isEnabled
        self.isExpanded = isExpanded
        self.setExpanded = setExpanded
        self.isInteractionBlocked = isInteractionBlocked
        observeMenus()
        updateEnabled()
    }

    deinit {
        timer?.invalidate()
        collapseWorkItem?.cancel()
        for observer in menuObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 设置里的开关变化后调用；关闭时立刻停掉轮询和待执行的收起。
    func updateEnabled() {
        if isEnabled() {
            startTimer()
        } else {
            stopTimer()
            cancelCollapse()
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        wasInside = false
    }

    private func observeMenus() {
        let center = NotificationCenter.default
        menuObservers.append(
            center.addObserver(
                forName: NSMenu.didBeginTrackingNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.isMenuTracking = true
                self?.cancelCollapse()
            }
        )
        menuObservers.append(
            center.addObserver(
                forName: NSMenu.didEndTrackingNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.isMenuTracking = false
                self?.tick()
            }
        )
    }

    private func tick() {
        guard isEnabled(), let panel else { return }
        guard panel.isVisible else {
            wasInside = false
            cancelCollapse()
            return
        }
        let inside = panel.frame.contains(NSEvent.mouseLocation)

        if !isExpanded() {
            // 边沿触发：只有鼠标从外到内才展开。
            // 这样手动收起后即使鼠标还停在小球上，也不会立刻弹回；
            // 拖动悬浮球/调整尺寸时也不抢占手势。
            if inside && !wasInside && !isInteractionBlocked() {
                setExpanded(true)
            }
        } else if inside {
            cancelCollapse()
        } else if isInteractionBlocked() || isMenuTracking {
            cancelCollapse()
        } else {
            scheduleCollapse()
        }

        wasInside = inside
    }

    private func scheduleCollapse() {
        guard collapseWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.collapseWorkItem = nil
            guard self.isEnabled(),
                  let panel,
                  panel.isVisible,
                  self.isExpanded(),
                  !self.isInteractionBlocked(),
                  !self.isMenuTracking else {
                return
            }
            let inside = panel.frame.contains(NSEvent.mouseLocation)
            guard !inside else {
                self.wasInside = true
                return
            }
            self.setExpanded(false)
            self.wasInside = false
        }
        collapseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + collapseDelay, execute: work)
    }

    private func cancelCollapse() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
    }
}
