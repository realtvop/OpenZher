import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../../domain/models/qr_pass.dart';

class QrPassCard extends StatelessWidget {
  final QrPass? qrPass;
  final bool isRefreshing;
  final VoidCallback onRefresh;

  const QrPassCard({
    super.key,
    required this.qrPass,
    required this.isRefreshing,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = M3ETheme.of(context).colorScheme;
    final pass = qrPass;
    final hasQr = pass != null && pass.payload.isNotEmpty;

    return Center(
      child: GestureDetector(
        onTap: isRefreshing
            ? null
            : () {
                M3EHaptics.trigger(M3EHapticFeedback.light);
                onRefresh();
              },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: hasQr ? Colors.white : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(24),
          ),
          child: hasQr
              ? QrImageView(
                  data: pass.payload,
                  version: QrVersions.auto,
                  size: 184,
                  backgroundColor: Colors.white,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Color(0xFF141E19),
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Color(0xFF141E19),
                  ),
                )
              : SizedBox(
                  width: 184,
                  height: 184,
                  child: Center(
                    child: isRefreshing
                        ? const M3ELoadingIndicator(
                            variant: M3ELoadingIndicatorVariant.contained,
                            size: 64,
                          )
                        : M3EShapeContainer.cookie6Sided(
                            width: 72,
                            height: 72,
                            color: scheme.secondaryContainer,
                            child: Center(
                              child: Icon(
                                M3EIcons.qr_code_rounded,
                                size: 32,
                                color: scheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                  ),
                ),
        ),
      ),
    );
  }
}
