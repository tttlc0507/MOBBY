import SwiftUI

/// Window-owned chrome delegates all content and sizing to the shared dock.
#if os(macOS)
struct PlayerBar: View {
    var body: some View {
        DesktopAppleMusicPlayerBar()
            .modifier(FloatingGlassSurface(shape: Capsule()))
            .modifier(NowPlayingZoomSourceReporter(cornerRadius: Theme.Layout.playerBarHeight / 2))
            .frame(maxWidth: 820)
            .padding(.horizontal, Theme.Layout.playerBarHorizontalMargin)
            .padding(.bottom, Theme.Layout.playerBarBottomMargin)
    }
}

/// Compact Apple Music–style floating capsule dock for macOS:
/// left transport cluster, centered track & scrubber strip, right lyrics/queue/volume.
private struct DesktopAppleMusicPlayerBar: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        GeometryReader { proxy in
            let showsProgress = proxy.size.width >= Theme.Layout.playerBarProgressMinimumWidth
            let sideWidth: CGFloat = proxy.size.width >= 660 ? 152 : 140
            HStack(spacing: 12) {
                transportControls
                    .frame(width: sideWidth, alignment: .leading)

                centerNowPlaying(showsProgress: showsProgress)
                    .frame(maxWidth: .infinity)

                trailingControls
                    .frame(width: sideWidth, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .frame(width: proxy.size.width, height: Theme.Layout.playerBarHeight)
        }
        .frame(height: Theme.Layout.playerBarHeight)
        .accessibilityElement(children: .contain)
    }

    private var orderActive: Bool { player.queueOrder != .listed }

    private var transportControls: some View {
        HStack(spacing: 2) {
            AppleMusicBarIconButton(
                icon: player.isFMMode ? "trash" : player.queueOrder.symbolName,
                label: player.isFMMode ? String(localized: "不喜欢") : String(localized: "随机播放"),
                size: 13,
                weight: .medium,
                side: 26,
                isActive: !player.isFMMode && orderActive,
                inactiveTint: .secondary,
                disabled: !player.hasCurrentTrack
            ) {
                if player.isFMMode { player.fmTrash() } else { player.cycleQueueOrder() }
            }

            AppleMusicBarIconButton(
                icon: "backward.fill",
                label: String(localized: "上一首"),
                size: 15,
                weight: .medium,
                side: 28,
                disabled: !player.hasCurrentTrack || player.isFMMode,
                action: player.previous
            )

            Button(action: player.togglePlayPause) {
                ZStack {
                    if player.showsPlaybackLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .medium))
                            .modifier(PlayerSymbolTransition(symbol: player.isPlaying ? "pause.fill" : "play.fill"))
                    }
                }
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
            }
            .buttonStyle(AppleMusicBarButtonStyle())
            .disabled(!player.hasCurrentTrack)
            .opacity(player.hasCurrentTrack ? 1 : 0.35)
            .accessibilityLabel(player.showsPlaybackLoading ? "正在加载" : (player.isPlaying ? "暂停" : "播放"))
            .accessibilityIdentifier("iPadPlayPauseButton")

            AppleMusicBarIconButton(
                icon: "forward.fill",
                label: String(localized: "下一首"),
                size: 15,
                weight: .medium,
                side: 28,
                disabled: !player.hasCurrentTrack,
                action: player.next
            )

            AppleMusicBarIconButton(
                icon: player.repeatMode == .one ? "repeat.1" : "repeat",
                label: String(localized: "循环模式"),
                size: 13,
                weight: .medium,
                side: 26,
                isActive: player.repeatMode != .off,
                inactiveTint: .secondary,
                disabled: !player.hasCurrentTrack || player.isFMMode,
                action: player.cycleRepeatMode
            )
        }
    }

    @ViewBuilder
    private func centerNowPlaying(showsProgress: Bool) -> some View {
        if let track = player.currentTrack {
            HStack(spacing: 10) {
                Button(action: openNowPlaying) {
                    CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(128))
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开完整播放器")
                .accessibilityIdentifier("iPadOpenNowPlaying")

                VStack(alignment: .leading, spacing: showsProgress ? 2 : 1) {
                    HStack(spacing: 4) {
                        Button(action: openNowPlaying) {
                            HStack(spacing: 5) {
                                Text(track.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .layoutPriority(1)
                                if showsProgress {
                                    Text("—")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.tertiary)
                                    Text(track.artistNames)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        NowPlayingTrackMoreMenu(
                            track: track,
                            tint: .secondary,
                            accessibilityID: "iPadDockMoreMenu",
                            showsLyricsAdjustment: false,
                            showsPlaybackControls: false,
                            showsPlaybackPanels: true,
                            usesPortraitStyle: false,
                            compactIconSize: 13.5,
                            compactButtonSide: 22
                        )
                    }
                    .frame(height: 17)

                    if showsProgress {
                        DesktopInlineScrubber()
                            .frame(height: 13)
                    } else {
                        Text(track.artistNames)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 420)
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    private var trailingControls: some View {
        HStack(spacing: 6) {
            PlayerFavoriteButton(
                trackID: player.currentTrack?.id,
                size: 15.5,
                side: 30,
                tint: .primary,
                weight: .medium,
                usesAppleMusicHover: true
            )
            .opacity(player.hasCurrentTrack ? 1 : 0.35)

            AppleMusicBarIconButton(
                icon: "quote.bubble",
                label: String(localized: "歌词"),
                size: 15.5,
                weight: .medium,
                side: 30,
                isActive: player.activePanel == .lyrics,
                disabled: !player.hasCurrentTrack
            ) {
                player.activePanel = player.activePanel == .lyrics ? nil : .lyrics
            }
            .contextMenu {
                Toggle("桌面歌词", isOn: $settings.showDesktopLyrics)
            }

            AppleMusicBarIconButton(
                icon: "list.bullet",
                label: String(localized: "播放列表"),
                size: 15.5,
                weight: .medium,
                side: 30,
                isActive: player.activePanel == .queue,
                disabled: !player.hasCurrentTrack || player.isFMMode
            ) {
                player.activePanel = player.activePanel == .queue ? nil : .queue
            }

            DesktopAppleMusicVolumeControl()
                .disabled(!player.hasCurrentTrack)
                .opacity(player.hasCurrentTrack ? 1 : 0.35)
        }
    }

    private func openNowPlaying() {
        guard player.hasCurrentTrack else { return }
        withAnimation(AppAnimation.smooth) { player.showNowPlaying = true }
    }
}

private struct AppleMusicBarIconButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 15
    var weight: Font.Weight = .medium
    var side: CGFloat = 30
    var isActive = false
    var inactiveTint: Color = .primary
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .modifier(PlayerSymbolTransition(symbol: icon))
                .font(.system(size: size, weight: weight))
                .foregroundStyle(isActive ? Theme.accent : inactiveTint)
                .frame(width: side, height: side)
                .contentShape(Circle())
        }
        .buttonStyle(AppleMusicBarButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct AppleMusicBarButtonStyle: ButtonStyle {
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0))
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

private struct DesktopAppleMusicVolumeControl: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.colorScheme) private var colorScheme
    @State private var showPopover = false

    private var volumeIcon: String {
        switch player.volume {
        case ...0.001: return "speaker.slash.fill"
        case ..<0.35: return "speaker.wave.1.fill"
        case ..<0.75: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            Image(systemName: volumeIcon)
                .modifier(PlayerSymbolTransition(symbol: volumeIcon))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(AppleMusicBarButtonStyle())
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            VStack(spacing: 10) {
                VolumeSlider()
                Divider().frame(width: 28)
                CurrentPlaybackDeviceButton(showsName: false, tint: .primary, iconSize: 15, buttonSide: 28)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
            .syncPopoverAppearance(to: colorScheme)
        }
        .accessibilityLabel("音量")
        .help("音量与输出设备")
    }
}

private struct DesktopInlineScrubber: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var clock = PlayerService.shared.clock
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var isDragging = false
    @State private var dragProgress: Double = 0
    @State private var dragDuration: TimeInterval = 0
    @State private var dragTrackID: Int?
    @State private var cancelledDuringGesture = false

    private var updatesContinuously: Bool {
        player.isPlaying && !player.isBuffering && !isDragging
            && windowVisibility.isVisible && scenePhase != .background
    }

    var body: some View {
        // 4 Hz keeps the thin dock progress bar visually continuous without
        // forcing 30 Hz Liquid Glass re-compositing while scrolling pages underneath.
        TimelineView(.animation(minimumInterval: 0.25, paused: !updatesContinuously)) { _ in
            let duration = isDragging ? dragDuration : player.duration
            let position = isDragging ? dragProgress : player.livePlaybackTime
            let elapsed = position.isFinite ? max(position, 0) : clock.progress
            let fraction = duration.isFinite && duration > 0 ? min(elapsed / duration, 1) : 0
            HStack(spacing: 6) {
                Text(Formatters.duration(elapsed))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                PlayerSlider(
                    fraction: fraction,
                    fillColor: .primary.opacity(0.65),
                    trackColor: .primary.opacity(0.14),
                    trackHeight: 3,
                    onChanged: { value in
                        guard !cancelledDuringGesture else { return }
                        if !isDragging {
                            guard player.duration.isFinite, player.duration > 0 else { return }
                            dragDuration = player.duration
                            dragTrackID = player.currentTrack?.id
                            isDragging = true
                            player.isScrubbing = true
                        }
                        guard dragTrackID == player.currentTrack?.id else {
                            cancelledDuringGesture = true
                            cancelScrubbing()
                            return
                        }
                        dragProgress = value * dragDuration
                    },
                    onEnded: { value in
                        if isDragging, dragTrackID == player.currentTrack?.id {
                            player.seek(to: value * dragDuration)
                        }
                        cancelScrubbing()
                        cancelledDuringGesture = false
                    },
                    onCancelled: {
                        cancelScrubbing()
                        cancelledDuringGesture = false
                    }
                )
                .frame(height: 13)
                Text("−" + Formatters.duration(max(0, duration - elapsed)))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .onChange(of: player.currentTrack?.id) { _, _ in
            if isDragging {
                cancelledDuringGesture = true
                cancelScrubbing()
            }
        }
        .onDisappear { cancelScrubbing() }
    }

    private func cancelScrubbing() {
        guard isDragging else { return }
        isDragging = false
        dragTrackID = nil
        dragDuration = 0
        player.isScrubbing = false
    }
}

#endif

/// One row on Mac and iPad, fitted to the space remaining beside the sidebar.
private struct DockedPlayerBar: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        GeometryReader { proxy in
            let showsProgress = proxy.size.width >= Theme.Layout.playerBarProgressMinimumWidth
            HStack(spacing: Theme.Spacing.component) {
                trackSummary
                    .frame(maxWidth: showsProgress ? 180 : .infinity, alignment: .leading)
                if showsProgress {
                    ScrubberLane()
                        .frame(minWidth: 140, maxWidth: .infinity)
                        .disabled(!player.hasCurrentTrack)
                        .opacity(player.hasCurrentTrack ? 1 : 0.4)
                }
                controls(showsPanelControls: proxy.size.width >= 640)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 16)
            .frame(width: proxy.size.width, height: Theme.Layout.playerBarHeight)
        }
        .frame(height: Theme.Layout.playerBarHeight)
        .accessibilityElement(children: .contain)
    }

    private var trackSummary: some View {
        Button {
            guard player.hasCurrentTrack else { return }
            #if os(iOS)
            if #available(iOS 18.0, *) {
                player.showNowPlaying = true
            } else {
                withAnimation(AppAnimation.smooth) { player.showNowPlaying = true }
            }
            #else
            withAnimation(AppAnimation.smooth) { player.showNowPlaying = true }
            #endif
        } label: {
            HStack(spacing: Theme.Spacing.control) {
                CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128))
                    .modifier(PlayerArtworkFrame(size: 40, style: .dock))
                VStack(alignment: .leading, spacing: 3) {
                    Text(player.currentTrack?.name ?? String(localized: "未在播放"))
                        .font(Theme.Typography.trackTitle)
                        .frame(height: 18)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(player.currentTrack?.artistNames ?? "Coda")
                        .font(Theme.Typography.secondary)
                        .frame(height: 16)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开完整播放器")
        .accessibilityIdentifier("iPadOpenNowPlaying")
    }

    private func controls(showsPanelControls: Bool) -> some View {
        HStack(spacing: 0) {
            favoriteButton
            PlayerTransportButton(icon: "backward.fill", label: "上一首", size: 24,
                                  width: 44, tint: .primary, height: 44,
                                  disabled: player.isFMMode, action: player.previous)
            PlayerPlayPauseButton(isPlaying: player.isPlaying, isLoading: player.showsPlaybackLoading,
                                  size: 26, width: 44, tint: .primary, height: 44,
                                  action: player.togglePlayPause)
                .accessibilityIdentifier("iPadPlayPauseButton")
            PlayerTransportButton(icon: "forward.fill", label: "下一首", size: 24,
                                  width: 44, tint: .primary, height: 44, action: player.next)
            CurrentPlaybackDeviceButton(showsName: false, tint: .primary)
            #if os(macOS)
            VolumeControl(controlWidth: 44)
            if showsPanelControls {
                PlayerTransportButton(icon: "quote.bubble", label: "歌词", size: 19,
                                      width: 44, tint: .primary, height: 44,
                                      active: player.activePanel == .lyrics) {
                    player.activePanel = player.activePanel == .lyrics ? nil : .lyrics
                }
                PlayerTransportButton(icon: "inset.filled.bottomthird.square", label: "桌面歌词", size: 19,
                                      width: 44, tint: .primary, height: 44,
                                      active: settings.showDesktopLyrics) {
                    settings.showDesktopLyrics.toggle()
                }
                PlayerTransportButton(icon: "list.bullet", label: "播放列表", size: 19,
                                      width: 44, tint: .primary, height: 44,
                                      active: player.activePanel == .queue, disabled: player.isFMMode) {
                    player.activePanel = player.activePanel == .queue ? nil : .queue
                }
            }
            #endif
            if let track = player.currentTrack {
                NowPlayingTrackMoreMenu(track: track, tint: .primary,
                                        accessibilityID: "iPadDockMoreMenu", showsLyricsAdjustment: false,
                                        showsPlaybackControls: true, showsPlaybackPanels: !showsPanelControls)
            } else {
                Image(systemName: "ellipsis")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .disabled(!player.hasCurrentTrack)
        .opacity(player.hasCurrentTrack ? 1 : 0.4)
    }

    private var favoriteButton: some View {
        PlayerFavoriteButton(trackID: player.currentTrack?.id, size: 22, side: 44)
    }
}

// MARK: - Icon button
#if os(macOS)

/// How the one queue-order control presents each state. Here rather than on
/// the enum itself so `QueueOrder` stays a pure Core type: three transports
/// (this bar, the now-playing page, the Dock menu) read the same two answers.
extension QueueOrder {
    /// `wand.and.stars` for AutoMix: it reads as "smart shuffle" next to the
    /// plain `shuffle` arrows, and the accent tint the button applies to any
    /// non-listed state carries the rest.
    var symbolName: String {
        switch self {
        case .listed, .shuffled: return "shuffle"
        case .autoMix: return "wand.and.stars"
        }
    }

    /// Tooltip / menu wording for the state the control is *in*.
    var controlHelp: LocalizedStringKey {
        switch self {
        case .listed, .shuffled: return "随机播放"
        case .autoMix: return "AutoMix 顺序"
        }
    }

    /// The Dock menu names all three states — it is a list of them rather than
    /// a button standing in one, so `listed` gets a word of its own.
    var menuTitle: String {
        switch self {
        case .listed: return String(localized: "列表顺序")
        case .shuffled: return String(localized: "随机播放")
        case .autoMix: return String(localized: "AutoMix 顺序")
        }
    }
}
#endif

struct PlayerIconButton: View {
    let icon: String
    var size: CGFloat = 14
    var isActive = false
    var disabled = false
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            Group {
                if icon == "heart" || icon == "heart.fill" {
                    PlayerHeartIcon(liked: icon == "heart.fill", size: size)
                } else {
                    Image(systemName: icon)
                        .modifier(PlayerSymbolTransition(symbol: icon))
                        .font(.system(size: size, weight: .medium))
                        .foregroundStyle(isActive ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                }
            }
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(backgroundColor)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .onHover { isHovering = $0 }
        .animation(AppAnimation.quick, value: isHovering)
    }

    private var backgroundColor: Color {
        let base: Color = colorScheme == .dark ? .white : .black
        if isHovering, !disabled { return base.opacity(0.08) }
        if isActive { return base.opacity(0.05) }
        return .clear
    }
}

/// Shared favorite glyph for song rows, the full player and playback controls.
struct PlayerHeartIcon: View {
    let liked: Bool
    var size: CGFloat = 22
    var tint: Color = .primary
    var weight: Font.Weight = .regular
    var feedbackTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(systemName: "heart")
                .opacity(liked ? 0 : 1)
            Image(systemName: "heart.fill")
                .foregroundStyle(Color(red: 1, green: 59 / 255.0, blue: 48 / 255.0))
                .opacity(liked ? 1 : 0)
        }
        .font(.system(size: size, weight: weight))
        .foregroundStyle(tint)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: liked)
        .modifier(PlayerSymbolBounce(trigger: feedbackTrigger))
        .accessibilityHidden(true)
    }
}

/// Keep animation identity with the song; optimistic state changes only fade.
/// A single bounce confirms a completed favorite request from this button.
struct PlayerFavoriteButton: View {
    let trackID: Int?
    var size: CGFloat = 22
    var side: CGFloat = 44
    var tint: Color = .primary
    var weight: Font.Weight = .regular
    var usesAppleMusicHover = false

    var body: some View {
        PlayerFavoriteButtonBody(trackID: trackID, size: size, side: side, tint: tint,
                                 weight: weight, usesAppleMusicHover: usesAppleMusicHover)
            .id(trackID)
    }
}

private struct PlayerFavoriteButtonBody: View {
    let trackID: Int?
    let size: CGFloat
    let side: CGFloat
    let tint: Color
    let weight: Font.Weight
    let usesAppleMusicHover: Bool
    @EnvironmentObject private var account: AccountStore
    @State private var feedbackTrigger = 0
    @State private var isUpdating = false

    var body: some View {
        let liked = trackID.map { account.isLiked($0) } ?? false
        let button = Button {
            guard let trackID, !isUpdating else { return }
            let session = account.sessionRevision
            isUpdating = true
            Task { @MainActor in
                defer { isUpdating = false }
                await account.toggleLike(trackID: trackID)
                if !liked, account.sessionRevision == session, account.isLiked(trackID) {
                    feedbackTrigger += 1
                }
            }
        } label: {
            PlayerHeartIcon(liked: liked, size: size, tint: tint, weight: weight, feedbackTrigger: feedbackTrigger)
                .frame(width: side, height: side)
                .contentShape(Circle())
        }
        #if os(macOS)
        Group {
            if usesAppleMusicHover {
                button.buttonStyle(AppleMusicBarButtonStyle())
            } else {
                button.buttonStyle(.pressable)
            }
        }
        .disabled(trackID == nil || !account.provider.supportsFavoriteChanges)
        .accessibilityLabel(liked ? "取消喜欢" : "喜欢")
        .accessibilityValue(liked ? "已喜欢" : "未喜欢")
        .help(liked ? String(localized: "取消喜欢") : String(localized: "喜欢"))
        #else
        button
            .buttonStyle(.pressable)
            .disabled(trackID == nil || !account.provider.supportsFavoriteChanges)
            .accessibilityLabel(liked ? "取消喜欢" : "喜欢")
            .accessibilityValue(liked ? "已喜欢" : "未喜欢")
            .help(liked ? String(localized: "取消喜欢") : String(localized: "喜欢"))
        #endif
    }
}

// MARK: - Like button

struct LikeButton: View {
    let trackID: Int
    var size: CGFloat = 13

    var body: some View {
        PlayerFavoriteButton(trackID: trackID, size: size, side: 26)
    }
}

// MARK: - Scrubber

/// Reuse the detail player's rail, time layout and seek handling on the dock.
struct ScrubberLane: View {
    var body: some View {
        NowPlayingScrubber(showsRemainingTime: true, tint: .primary, showsQualityControl: false, alignsWithTrackSummary: true)
            .frame(maxWidth: 460)
    }
}

/// The system-volume adapter supplies its observed level on iOS.
struct PlayerVolumeIcon: View {
    let volume: Double
    var size: CGFloat = 15

    private var symbol: String {
        switch volume {
        case ...0.001: return "speaker.slash.fill"
        case ..<0.35: return "speaker.wave.1.fill"
        case ..<0.7: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size))
            .modifier(PlayerSymbolTransition(symbol: symbol))
            .frame(width: 22)
            .accessibilityHidden(true)
    }
}

// MARK: - Volume

struct VolumeControl: View {
    var controlWidth: CGFloat = 26
    @EnvironmentObject private var player: PlayerService
    @State private var showPopover = false

    var body: some View {
        Group {
            if controlWidth == 44 {
                PlayerTransportButton(icon: volumeIcon, label: "音量", size: 19,
                                      width: 44, tint: .primary, height: 44) {
                    showPopover.toggle()
                }
            } else {
                PlayerIconButton(icon: volumeIcon, size: 13) { showPopover.toggle() }
            }
        }
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            VolumeSlider()
                .padding(.vertical, 12)
                .padding(.horizontal, 10)
        }
        .help("音量")
    }

    private var volumeIcon: String {
        switch player.volume {
        case 0: return "speaker.slash"
        case ..<0.4: return "speaker.wave.1"
        case ..<0.75: return "speaker.wave.2"
        default: return "speaker.wave.3"
        }
    }
}

struct VolumeSlider: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        PlayerSlider(
            fraction: Double(player.volume), axis: .vertical, fillColor: .primary,
            trackColor: .primary.opacity(NowPlayingSliderStyle.trackOpacity),
            onChanged: { player.volume = Float($0) },
            onEnded: { player.volume = Float($0) }
        )
        .frame(width: 22, height: 110)
    }

}

#if os(iOS)
/// Align the window-owned dock with the detail column without making the
/// navigation hierarchy observe every split-view geometry update.
struct IPadMainColumnPlayerBar: View {
    @ObservedObject var geometry: MainColumnGeometry

    var body: some View {
        Group {
            // A zero-width proposal still lets the fixed-size transport
            // buttons draw outside the window during the first scene layout.
            if geometry.layout.width > 0 {
                IPadDockedPlayerBar()
                    // Preserve artwork and native controls across rotation;
                    // changing identity on every width update flashes the dock.
                    .transaction { $0.animation = nil }
                    .padding(.horizontal, Theme.Layout.iPadPlayerBarHorizontalMargin)
                    .padding(.bottom, Theme.Layout.iPadPlayerBarBottomMargin)
                    .frame(width: geometry.layout.width)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

/// Same shape and contrast rules on supported iPadOS versions; the OS only
/// changes the material implementation.
struct IPadFloatingSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Layout.iPadChromeCornerRadius, style: .continuous)
        // Sidebar, back button and dock all float over the page.
        content
            .blocksTouchPassThrough(in: shape)
            .modifier(FloatingGlassSurface(shape: shape))
    }
}

/// A floating playback surface shared by all iPad destinations.
struct IPadDockedPlayerBar: View {
    @Environment(\.nowPlayingTransitionNamespace) private var transitionNamespace

    var body: some View {
        DockedPlayerBar()
            .modifier(IPadFloatingSurface())
            .nowPlayingTransitionSource(in: transitionNamespace)
            .accessibilityIdentifier("iPadPlayerDock")
    }
}

#endif

/// One transport row for iPhone and iPad, in either orientation.
struct PlayerTransportControls: View {
    @EnvironmentObject private var player: PlayerService
    let width: CGFloat
    var height: CGFloat = 64
    /// The split player lets glyphs grow with its cover.
    var maxGlyphScale: CGFloat = 1

    private var glyphScale: CGFloat { min(maxGlyphScale, width / 280) }

    private var orderIcon: String {
        #if os(macOS)
        player.queueOrder.symbolName
        #else
        "shuffle"
        #endif
    }

    private var orderActive: Bool {
        #if os(macOS)
        player.queueOrder != .listed
        #else
        player.shuffleEnabled
        #endif
    }

    private func cycleOrder() {
        #if os(macOS)
        player.cycleQueueOrder()
        #else
        player.toggleShuffle()
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            PlayerTransportButton(
                icon: player.isFMMode ? "trash" : orderIcon,
                label: player.isFMMode ? "不喜欢" : "随机播放",
                size: 17 * glyphScale, width: width / 5, height: height,
                active: !player.isFMMode && orderActive
            ) {
                if player.isFMMode { player.fmTrash() } else { cycleOrder() }
            }
            PlayerTransportButton(icon: "backward.fill", label: "上一首", size: 28 * glyphScale,
                                  width: width / 5, height: height, disabled: player.isFMMode, action: player.previous)
            PlayerPlayPauseButton(isPlaying: player.isPlaying, isLoading: player.showsPlaybackLoading,
                                  size: 40 * glyphScale, width: width / 5, height: height,
                                  action: player.togglePlayPause)
                .accessibilityIdentifier("iPadPlayPauseButton")
            PlayerTransportButton(icon: "forward.fill", label: "下一首", size: 28 * glyphScale,
                                  width: width / 5, height: height, action: player.next)
            PlayerTransportButton(icon: player.repeatMode == .one ? "repeat.1" : "repeat",
                                  label: "循环模式", size: 17 * glyphScale, width: width / 5, height: height,
                                  active: player.repeatMode != .off, disabled: player.isFMMode,
                                  action: player.cycleRepeatMode)
        }
    }
}

enum PlayerControlAppearance {
    static let tint: Color = .white
    static let barTint: Color = .primary
}

/// Shared transport appearance for full and docked playback controls.
struct PlayerTransportButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 28
    let width: CGFloat
    var tint: Color = PlayerControlAppearance.tint
    var height: CGFloat = 64
    var active = false
    var disabled = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .modifier(PlayerSymbolTransition(symbol: icon))
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: width, height: height)
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(tint.opacity(active ? 0.14 : 0))
                        .frame(width: min(width, size + 16), height: min(height, size + 12))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerTransportButtonStyle(diameter: min(width, height, size + 16), tint: tint))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: active)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(Text(label))
        .accessibilityValue(active ? "已开启" : "")
    }
}

struct PlayerPlayPauseButton: View {
    let isPlaying: Bool
    let isLoading: Bool
    var size: CGFloat = 40
    let width: CGFloat
    var tint: Color = PlayerControlAppearance.tint
    var height: CGFloat = 64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView().tint(tint)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size, weight: .semibold))
                        .modifier(PlayerSymbolTransition(symbol: isPlaying ? "pause.fill" : "play.fill"))
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .foregroundStyle(tint)
        }
        .buttonStyle(PlayerTransportButtonStyle(diameter: min(width, height, size + 16), tint: tint))
        .accessibilityLabel(isLoading ? "正在加载" : (isPlaying ? "暂停" : "播放"))
    }
}
