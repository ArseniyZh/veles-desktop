import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/catalog/components/catalog_buttons_section.dart';
import 'package:veles_desktop/catalog/components/catalog_fields_section.dart';
import 'package:veles_desktop/catalog/components/catalog_header.dart';
import 'package:veles_desktop/catalog/components/catalog_panel_section.dart';
import 'package:veles_desktop/catalog/components/catalog_status_section.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogPage extends StatelessWidget {
  const CatalogPage({super.key});

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(metrics.pagePadding),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: metrics.contentWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CatalogHeader(),
                SizedBox(height: metrics.sectionGap),
                const CatalogButtonsSection(),
                SizedBox(height: metrics.sectionGap),
                const CatalogFieldsSection(),
                SizedBox(height: metrics.sectionGap),
                const CatalogStatusSection(),
                SizedBox(height: metrics.sectionGap),
                const CatalogPanelSection(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
