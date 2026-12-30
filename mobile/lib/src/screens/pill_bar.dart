import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class PillTab {
  const PillTab(this.icon, this.selectedIcon, this.label, {this.count = 0});

  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// Shown beside the icon unless it is zero.
  final int count;
}

/// The main pages of the app, on a rounded bar that floats above the lower edge.
class PillBar extends StatelessWidget {
  const PillBar({required this.tabs, required this.selected, required this.onSelected, super.key});

  final List<PillTab> tabs;
  final int selected;
  final void Function(int) onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        child: Center(
          heightFactor: 1,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.all(5),
            decoration: ShapeDecoration(
              color: theme.cardTheme.color,
              shape: StadiumBorder(side: BorderSide(color: theme.colorScheme.outlineVariant)),
            ),
            child: Row(
              children: [
                for (final (index, tab) in tabs.indexed)
                  Expanded(child: _button(theme.colorScheme, tab, index)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(ColorScheme colors, PillTab tab, int index) {
    final active = index == selected;
    // Charcoal with white, or in the dark look amber with charcoal.
    final colour = active ? colors.onPrimary : colors.onSurfaceVariant;
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        color: active ? colors.primary : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onSelected(index),
          child: Container(
            height: 54,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                children: [
                  Badge(
                    isLabelVisible: tab.count > 0,
                    backgroundColor: Brand.amber,
                    textColor: Brand.charcoal,
                    label: Text('${tab.count}'),
                    child: Icon(active ? tab.selectedIcon : tab.icon, size: 23, color: colour),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tab.label,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colour),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
