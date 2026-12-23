import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/playback/states/live_play_state.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_interaction_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_message_delivery_queue.dart';

Duration? _nextSuperChatExpiryDelay(Iterable<LiveSuperChatMessage> messages, DateTime now) {
  final iterator = messages.iterator;
  if (!iterator.moveNext()) return null;
  var nextExpiry = iterator.current.endTime;
  while (iterator.moveNext()) {
    final candidate = iterator.current.endTime;
    if (candidate.isBefore(nextExpiry)) nextExpiry = candidate;
  }
  final remaining = nextExpiry.difference(now);
  return remaining.isNegative || remaining == Duration.zero ? const Duration(milliseconds: 1) : remaining;
}

/// Owns the room's client-side danmaku feed: the bounded message history,
/// super-chat expiry, local echoes and retraction removal.
///
/// Transport/websocket lifecycle stays in `DanmakuController`; this mixin only
/// manages presentation-facing message state and keeps it independent from
/// room loading, IPTV switching and page presentation.
mixin LivePlayDanmakuMixin on GetxController {
  Rx<LivePlayState> get state;
  Site get currentSite;
  bool get isPlaybackOwnerClosed;
  bool isRoomLoadCurrent(int epoch, LiveRoom liveroom);
  void updateRoom({
    LiveRoom? liveroom,
    bool? isLiving,
    bool? success,
    bool? isLoading,
    String? loadError,
    String? webPlaybackUrl,
  });

  final LocalInteractionController localInteractionController = Get.find<LocalInteractionController>();

  final RxList<LiveMessage> danmakuMessages = <LiveMessage>[].obs;
  final _danmakuRemovals = StreamController<bool Function(LiveMessage)>.broadcast(sync: true);
  Stream<bool Function(LiveMessage)> get danmakuRemovals => _danmakuRemovals.stream;
  final RxInt danmakuPresentationRevision = 0.obs;
  final Rxn<LiveMessage> localGiftEffect = Rxn<LiveMessage>();
  final RxList<LiveSuperChatMessage> superChats = <LiveSuperChatMessage>[].obs;

  static const int _maxDanmakuHistory = 500;
  static const int _maxPendingDanmakuBatch = 200;
  // The on-video barrage receives messages directly from DanmakuController.
  // This buffer only feeds the virtualized history list, whose own visual
  // cadence is 80 ms. A 64 ms batch halves full 500-item RxList copies in busy
  // rooms without slowing the moving barrage or local messages (which flush
  // immediately).
  static const Duration _danmakuBatchWindow = Duration(milliseconds: 64);
  static const Duration localChatDeliveryDelay = Duration(seconds: 2);

  Timer? _superChatExpiryTimer;
  Timer? _localGiftEffectTimer;
  Timer? _danmakuFlushTimer;
  final List<LiveMessage> _pendingDanmakuMessages = <LiveMessage>[];
  late final LocalMessageDeliveryQueue _localMessageDeliveryQueue;

  void initDanmakuFeed() {
    _localMessageDeliveryQueue = LocalMessageDeliveryQueue(onDeliver: _deliverLocalMessage);
  }

  Future<void> getSuperChatMessage(LiveRoom liveroom, {required int loadEpoch}) async {
    if (!isRoomLoadCurrent(loadEpoch, liveroom)) return;
    final liveSite = currentSite.liveSite;
    try {
      final sc = await liveSite.getSuperChatMessage(liveroom: liveroom);
      if (isClosed || isPlaybackOwnerClosed || !isRoomLoadCurrent(loadEpoch, liveroom)) return;
      addBatchSuperChat(sc);
    } catch (e) {
      if (!isClosed && !isPlaybackOwnerClosed && isRoomLoadCurrent(loadEpoch, liveroom)) {
        addSystemMessage(i18n('live_sc_read_failed'));
      }
    }
  }

  void addAddSuperChat(LiveMessage msg) {
    addSingleSuperChat(msg.data as LiveSuperChatMessage);
  }

  void _removeExpiredSuperChats() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final filtered = superChats.where((x) => x.endTime.millisecondsSinceEpoch > now).toList(growable: false);
    if (filtered.length != superChats.length) {
      superChats.assignAll(filtered);
    }
    _scheduleSuperChatExpiry();
  }

  void _scheduleSuperChatExpiry() {
    _superChatExpiryTimer?.cancel();
    _superChatExpiryTimer = null;
    if (isClosed || isPlaybackOwnerClosed) return;
    final delay = _nextSuperChatExpiryDelay(superChats, DateTime.now());
    if (delay == null) return;
    _superChatExpiryTimer = Timer(delay, _removeExpiredSuperChats);
  }

  void addSingleSuperChat(LiveSuperChatMessage item) {
    final next = <LiveSuperChatMessage>{...superChats, item}.toList(growable: false);
    superChats.assignAll(next);
    _scheduleSuperChatExpiry();
  }

  void addBatchSuperChat(List<LiveSuperChatMessage> sc) {
    if (sc.isEmpty) return;
    final next = <LiveSuperChatMessage>{...superChats, ...sc}.toList(growable: false);
    superChats.assignAll(next);
    _scheduleSuperChatExpiry();
  }

  void clearSuperChats() {
    _superChatExpiryTimer?.cancel();
    _superChatExpiryTimer = null;
    if (superChats.isNotEmpty) superChats.clear();
  }

  void updateDanmaku({List<LiveMessage>? messages}) {
    if (messages != null) {
      danmakuMessages.assignAll(messages);
    }
  }

  void addDanmakuMessage(LiveMessage msg, {bool immediate = false}) {
    if (isClosed) return;
    if (_pendingDanmakuMessages.length >= _maxPendingDanmakuBatch) {
      _pendingDanmakuMessages.removeAt(0);
    }
    _pendingDanmakuMessages.add(msg);
    if (immediate) {
      _danmakuFlushTimer?.cancel();
      _danmakuFlushTimer = null;
      flushDanmakuMessages();
      return;
    }
    _danmakuFlushTimer ??= Timer(_danmakuBatchWindow, flushDanmakuMessages);
  }

  void flushDanmakuMessages() {
    _danmakuFlushTimer?.cancel();
    _danmakuFlushTimer = null;
    if (_pendingDanmakuMessages.isEmpty || isClosed) return;
    final next = <LiveMessage>[...danmakuMessages, ..._pendingDanmakuMessages];
    _pendingDanmakuMessages.clear();
    if (next.length > _maxDanmakuHistory) {
      next.removeRange(0, next.length - _maxDanmakuHistory);
    }
    danmakuMessages.assignAll(next);
  }

  void removeDanmakuWhere(bool Function(LiveMessage message) predicate) {
    if (!_danmakuRemovals.isClosed) _danmakuRemovals.add(predicate);
    _pendingDanmakuMessages.removeWhere(predicate);
    final next = danmakuMessages.where((message) => !predicate(message)).toList(growable: false);
    if (next.length != danmakuMessages.length) danmakuMessages.assignAll(next);
  }

  void removeRetractedMessages(LiveRetraction target) {
    if (isClosed) return;
    removeDanmakuWhere(
      (message) => target.matches(userId: message.userId, userName: message.userName, messageId: message.messageId),
    );
    if (target.all) {
      clearRenderedDanmaku();
    } else {
      state.value.player.videoController?.retractDanmaku(
        (message) => target.matches(userId: message.userId, userName: message.userName, messageId: message.messageId),
      );
    }
  }

  void updateRuntimeAudience(dynamic value) {
    if (isClosed) return;
    final update = value is LiveAudienceUpdate ? value : null;
    final rawValue = (update?.value ?? value)?.toString().trim() ?? '';
    if (!RegExp(r'[0-9]').hasMatch(rawValue)) return;
    final count = LiveRoom.parseAudienceNumber(rawValue);
    final detail = state.value.room.detail;
    if (detail == null) return;
    if (count < 0) return;
    final text = count.toString();
    final inferredKind = detail.platform == Sites.bilibiliSite
        ? LiveAudienceMetricKind.popularity
        : LiveAudienceMetricKind.onlineViewers;
    final kind = update?.kind ?? inferredKind;
    final candidate = switch (kind) {
      LiveAudienceMetricKind.popularity => detail.copyWith(
        watching: text,
        popularity: text,
        audienceMetricType: AudienceMetricType.popularity,
      ),
      LiveAudienceMetricKind.onlineViewers => detail.copyWith(onlineViewers: text),
      LiveAudienceMetricKind.totalViewers => detail.copyWith(totalViewers: text),
    };
    updateRoom(liveroom: candidate.withAudienceFallbackFrom(detail));
  }

  void emitLocalMessage(LiveMessage msg, {required bool showAsDanmaku, Duration delay = Duration.zero}) {
    if (!localInteractionController.enabled.v) return;
    final targetRoom = state.value.room.detail;
    if (targetRoom == null) return;
    _localMessageDeliveryQueue.schedule(
      LocalMessageDelivery(
        message: msg,
        showAsDanmaku: showAsDanmaku,
        roomId: targetRoom.roomId,
        platform: targetRoom.platform,
      ),
      delay: delay,
    );
  }

  void cancelPendingLocalMessages() => _localMessageDeliveryQueue.cancelAll();

  void _deliverLocalMessage(LocalMessageDelivery delivery) {
    final currentRoom = state.value.room.detail;
    if (isClosed || isPlaybackOwnerClosed || currentRoom == null || !delivery.matchesRoom(liveroom: currentRoom)) {
      return;
    }
    final msg = delivery.message;
    addDanmakuMessage(msg, immediate: true);
    if (delivery.showAsDanmaku) state.value.player.videoController?.sendDanmaku(msg);
    if (msg.type == LiveMessageType.gift && localInteractionController.enableGiftEffects.v) {
      localGiftEffect.v = msg;
      _localGiftEffectTimer?.cancel();
      _localGiftEffectTimer = Timer(const Duration(seconds: 3), () => localGiftEffect.v = null);
    }
  }

  void addSystemMessage(String text) {
    final msg = LiveMessage(
      type: LiveMessageType.chat,
      userName: i18n('system_message'),
      message: text,
      color: LiveMessageColor.white,
    );
    addDanmakuMessage(msg);
  }

  void clearDanmakuMessages() {
    _danmakuFlushTimer?.cancel();
    _danmakuFlushTimer = null;
    _pendingDanmakuMessages.clear();
    danmakuMessages.clear();
    clearRenderedDanmaku();
  }

  void updateDanmakuRoomId(String? roomId) {
    if (state.value.danmaku.currentDanmakuRoomId == roomId) return;
    state.value = state.value.copyWith(danmaku: state.value.danmaku.copyWith(currentDanmakuRoomId: roomId));
  }

  void clearRenderedDanmaku() {
    state.value.player.videoController?.clearDanmaku();
  }

  void disposeDanmakuFeed() {
    _superChatExpiryTimer?.cancel();
    _superChatExpiryTimer = null;
    if (superChats.isNotEmpty) superChats.clear();
    _localGiftEffectTimer?.cancel();
    _localGiftEffectTimer = null;
    _localMessageDeliveryQueue.dispose();
    _danmakuFlushTimer?.cancel();
    _danmakuFlushTimer = null;
    _pendingDanmakuMessages.clear();
    unawaited(_danmakuRemovals.close());
  }
}
