import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';

/// Branded Spliqo QR code widget with high error correction and a centered logo.
///
/// Uses `QrErrorCorrectLevel.H` (30% recovery) so standard phone camera readers
/// and Spliqo's in-app scanner decode reliably around the center emblem (~22% area).
class SpliqoQrCode extends StatelessWidget {
  const new({
    required this.data,
    this.size = 188,
    this.semanticsLabel = 'Spliqo split invite QR code',
    super.key,
  });

  final String data;
  final double size;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final logoContainerSize = size * 0.24;
    final logoPadding = size * 0.022;

    return Semantics(
      label: semanticsLabel,
      image: true,
      child: Container(
        // Quiet zone stays pure white even in dark mode for reliable optical scanning.
        padding: const EdgeInsets.all(AppSpacing.sm + 2),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: AppRadius.roundedMd,
          border: Border.all(
            color: AppColors.brandPrimaryBorderLight,
            width: 1.5,
          ),
        ),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              QrImageView(
                data: data,
                size: size,
                padding: EdgeInsets.zero,
                backgroundColor: AppColors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.H,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: AppColors.brandPrimaryDeep,
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: AppColors.qrInk,
                ),
              ),
              Container(
                width: logoContainerSize,
                height: logoContainerSize,
                padding: EdgeInsets.all(logoPadding),
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(logoContainerSize * 0.26),
                  border: Border.all(color: AppColors.borderLight),
                  boxShadow: AppShadows.softCard,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(logoContainerSize * 0.18),
                  child: Image.asset(
                    'assets/images/spliqo_logo.png',
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.qr_code_2_rounded,
                      color: AppColors.brandPrimaryDeep,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
