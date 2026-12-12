import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/dictation_settings.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/settings/dictation_settings_card.dart';
import 'package:veles_desktop/ui/features/settings/settings_controller.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.controller});
  final SettingsController? controller;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  late final SettingsController _controller;
  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? SettingsController();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_controller.initialize());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_controller.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _controller,
        builder: (BuildContext context, Widget? child) {
          final VelesMetrics metrics = VelesMetrics.of(context);
          final ThemeData theme = Theme.of(context);
          final DictationSettings? settings = _controller.settings;
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: SingleChildScrollView(
              padding: EdgeInsets.all(metrics.pagePadding),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: metrics.contentWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Semantics(
                            label: 'Назад',
                            child: IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back_rounded),
                            ),
                          ),
                          SizedBox(width: metrics.itemGap),
                          Expanded(
                            child: Text(
                              'Настройки',
                              style: theme.textTheme.headlineSmall,
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: metrics.sectionGap),
                      if (_controller.error case final String error) ...[
                        Text(
                          error,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                        SizedBox(height: metrics.itemGap),
                        VelesButton(
                          label: 'Повторить',
                          variant: VelesButtonVariant.secondary,
                          onPressed: _controller.busy
                              ? null
                              : () => unawaited(_controller.refresh()),
                        ),
                        SizedBox(height: metrics.sectionGap),
                      ],
                      if (settings == null && _controller.error == null)
                        const Center(child: VelesActivityIndicator()),
                      if (settings != null)
                        DictationSettingsCard(
                          settings: settings,
                          controller: _controller,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
