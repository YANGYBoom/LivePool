import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/features/settings/pages/page_settings_page.dart';
import 'package:livepool/features/settings/pages/room_card_settings_page.dart';

/// 页面与卡片：把原先藏在「主题定制」里的房间卡片、分页交互收拢成一级入口。
class PagesCardsSettingsPage extends StatelessWidget {
  const PagesCardsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18nOr('my_entry_pages_cards', '页面与卡片'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          context.buildGroupTitle(i18nOr('my_entry_pages_cards', '页面与卡片')),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.layout_2_line,
              title: i18n('room_card_settings'),
              subtitle: i18n('room_card_settings_subtitle'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Get.to(() => const RoomCardSettingsPage()),
            ),
            context.buildTile(
              icon: Remix.pages_line,
              title: i18n('page_settings'),
              subtitle: i18n('page_settings_subtitle'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Get.to(() => const PageSettingsPage()),
            ),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}
