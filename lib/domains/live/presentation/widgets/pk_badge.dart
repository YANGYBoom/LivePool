import 'package:livepool/core/index.dart';

/// 封面上的「PK」标签，用来在直播列表里一眼认出在对战的房间。
///
/// 单独做成一个组件，而不是复用 [CountChip]，是因为它的语义不同：
/// CountChip 表达一个可以变动的数量，这个标签表达一个二元状态。状态标签
/// 不需要跟随数字宽度抖动，也不该跟着主题色走 —— 换主题时如果它变成淡色，
/// 在一排封面里就彻底失去了「扫一眼能看见」的作用。
class PkBadge extends StatelessWidget {
  const PkBadge({super.key, this.dense = false});

  /// 紧凑模式：小卡片、窄列表。字号和留白同时缩，只缩字号会让胶囊显得空。
  final bool dense;

  /// 固定的战斗红。刻意不走主题色：这是个状态标记，不是品牌色。
  static const Color _pkColor = Color(0xFFE5314B);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: i18nOr('room_badge_pk_semantic', '正在 PK 对战'),
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('room-card-pk-badge'),
        padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 7, vertical: dense ? 2 : 3),
        decoration: BoxDecoration(
          color: _pkColor,
          borderRadius: BorderRadius.circular(dense ? 6 : 7),
        ),
        child: Text(
          'PK',
          maxLines: 1,
          // 小屏上封面被压得很扁，缩写比全称活得久：'PK' 两个字母几乎不可能溢出。
          style: AppTextStyles.t11.copyWith(
            fontSize: dense ? 9.5 : 11,
            height: 1.15,
            letterSpacing: 0.3,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// 该房间要不要显示 PK 标签。
///
/// 抽成顶层函数是为了让「什么时候显示」这条规则能被单测盯住。三个条件缺一不可：
/// - [LiveRoom.isPk] 必须为 true。null（平台没告诉我们）和 false（明确没在 PK）
///   都不显示：宁可漏标，也不要在一个纯单播房间上挂个 PK。
/// - 必须正在直播。下播之后 state 里可能还留着最后一轮的快照，标签留在一个
///   黑屏房间上只会误导。
/// - 回放/轮播不显示，它们不是「正在对战」。
bool shouldShowPkBadge(LiveRoom room) {
  if (room.isPk != true) return false;
  if (!room.isLiveNow) return false;
  return true;
}

/// 控制条上的「PK 分屏」入口该不该出现。
///
/// 规则：**画面里确实有多人时出现；平台明确说在 PK/连麦时也出现；用户手动
/// 选过区域时也出现**（留退出入口）。单人房不给按钮 —— 点下去只能把画面放大
/// 成一块局部，那是另一件事，挂着只会让人以为房间在 PK。
///
/// ## 两路信号，各补对方的盲区
///
/// - **[hasDetectedSplit]**：进房时从画面上认出来的格子数。这是唯一能覆盖
///   「虎牙/斗鱼连麦房」的信号 —— 那两个平台的详情响应里连一个 PK 相关的键
///   都没有。
/// - **[platformSaysPk]**：平台下发的「正在 PK」字段（目前只有 B 站有
///   `pk_status` / `pk_id`，走 `getInfoByRoom` 的 `room_info`）。它比画面
///   判断更稳：设备实测 B 站连麦房（10984778，1 大格 + 右侧 2/3 小格）的
///   画面识别三帧里有两帧失手（亮色动漫画面 + 礼物横幅干扰），最终投票成
///   `single`，而 `isPk` 是 true —— 这一路把入口救了回来。
///
/// 两者是**或**的关系：
///
/// | 场景 | 画面识别 | 平台字段 | 结果 |
/// | --- | --- | --- | --- |
/// | 虎牙 1v1 连麦 | 认得出 | 无此字段 | 显示 |
/// | B 站 1+3 连麦（陈姜姜 房） | 认得出 | `pk_status=0` | 显示 |
/// | B 站 1+2 连麦（桃桃栀Momochi 房） | 两帧失手 | true | 显示 |
/// | 单人房（爱晓青呀 房） | single | 无/false | 隐藏 |
///
/// ## 关于「单人房误挂」的一次误判记录
///
/// 第六代曾因为一张「单人画面」截图把平台信号撤掉。后来复查发现那张截图
/// 是缓冲时的封面图（叠加了「正在缓冲…」），该房间实际是多人连麦 ——
/// 也就是说那次不是平台字段误报，而是**用错了证据**。采样 150 个在播房间
/// 的 `pk_status` 全为 0，没有任何证据显示它会在单人房为真，所以恢复。
///
/// 仍需保留的例外：**用户已经手动选了区域**时必须继续显示 —— 否则用户裁进
/// 单人画面后，画面只剩一格，识别结果变成 single，入口消失，就再也回不到
/// 整幅画面了。
bool shouldShowSplitRegionEntry({
  bool hasDetectedSplit = false,
  bool hasManualRegion = false,
  bool platformSaysPk = false,
}) => hasDetectedSplit || hasManualRegion || platformSaysPk;