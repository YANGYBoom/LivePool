import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';
import 'package:livepool/core/widgets/common_appbar_actions.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/areas/areas_controller.dart';
import 'package:livepool/domains/live/presentation/areas/areas_grid_view.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

/// 「夜场放映厅」设计的分区入口：先呈现平台矩阵卡片墙，点进某个平台后
/// 沿用原有分区列表（夜场配色）并可在顶部直接切换平台。
class NightHallAreasPage extends StatefulWidget {
  const NightHallAreasPage({super.key, required this.sites, required this.controller});

  final List<Site> sites;
  final AreasController controller;

  @override
  State<NightHallAreasPage> createState() => _NightHallAreasPageState();
}

class _NightHallAreasPageState extends State<NightHallAreasPage> {
  String? _selectedSiteId;

  @override
  void initState() {
    super.initState();
    widget.controller.tabController.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    widget.controller.tabController.removeListener(_onTabChanged);
    super.dispose();
  }

  void _onTabChanged() {
    if (!mounted || _selectedSiteId == null) return;
    final int index = widget.controller.tabController.index;
    if (index < 0 || index >= widget.sites.length) return;
    final String id = widget.sites[index].id;
    if (id != _selectedSiteId) setState(() => _selectedSiteId = id);
  }

  void _enter(Site site) {
    final int index = widget.sites.indexWhere((Site item) => item.id == site.id);
    if (index >= 0 && widget.controller.tabController.index != index) {
      widget.controller.tabController.animateTo(index, curve: Curves.easeOutCubic);
    }
    setState(() => _selectedSiteId = site.id);
  }

  Widget _buildHeader(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 12, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    i18n('areas_title'),
                    style: TextStyle(
                      fontSize: 34,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                const CommonAppBarActions(),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              width: 34,
              height: 2.5,
              decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 12),
            Text(
              i18n('night_hall_areas_subtitle'),
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMatrix(BuildContext context) {
    final double bottomInset = GlassNavBar.contentInset + MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: CustomScrollView(
        slivers: <Widget>[
          SliverSafeArea(bottom: false, sliver: SliverToBoxAdapter(child: const SizedBox(height: 4))),
          _buildHeader(context),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                mainAxisExtent: 132,
              ),
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) =>
                    _NightPlatformCard(site: widget.sites[index], onTap: () => _enter(widget.sites[index])),
                childCount: widget.sites.length,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlatform(BuildContext context) {
    final int index = widget.sites.indexWhere((Site site) => site.id == _selectedSiteId);
    final Site? currentSite = index >= 0 ? widget.sites[index] : null;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
              child: Row(
                children: <Widget>[
                  IconButton(
                    tooltip: i18n('back'),
                    onPressed: () => setState(() => _selectedSiteId = null),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  if (currentSite != null) PlatformLogo(site: currentSite, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      currentSite?.name ?? i18n('areas_title'),
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const CommonAppBarActions(),
                ],
              ),
            ),
            Padding(
              // 平台条自带 16 px 内边距，这里不再额外包横向留白。
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 0),
              child: PlatformDropdownSelector(sites: widget.sites, controller: widget.controller.tabController),
            ),
            Expanded(
              child: TabBarView(
                controller: widget.controller.tabController,
                physics: const NeverScrollableScrollPhysics(),
                children: widget.sites.map((Site e) => AreaGridView(e.id)).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _selectedSiteId == null ? _buildMatrix(context) : _buildPlatform(context);
  }
}

class _NightPlatformCard extends StatelessWidget {
  const _NightPlatformCard({required this.site, required this.onTap});

  final Site site;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const Color accent = NightHallPalette.accent;
    return Semantics(
      button: true,
      label: site.name,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF1A212B), Color(0xFF131920)],
            ),
            border: Border.all(color: const Color(0xFF26313C), width: 1),
            boxShadow: <BoxShadow>[
              BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 5)),
            ],
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: PlatformLogo(site: site, size: 26),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      site.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFFE8F2F0)),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      i18n('night_hall_areas_enter'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: Color(0xFF8FA3A0)),
                    ),
                  ),
                  const _SignalBars(color: accent),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SignalBars extends StatelessWidget {
  const _SignalBars({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    const List<double> heights = <double>[6, 11, 16, 9, 13];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < heights.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 2.5),
          Container(
            width: 3,
            height: heights[i],
            decoration: BoxDecoration(
              color: color.withValues(alpha: i.isEven ? 0.95 : 0.55),
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ],
      ],
    );
  }
}
