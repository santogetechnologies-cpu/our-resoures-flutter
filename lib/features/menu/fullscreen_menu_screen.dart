import 'package:flutter/material.dart';
import '../../core/constants/app_assets.dart';
import '../../core/dialogs/pdf_viewer_dialog.dart';
import '../start/start_screen.dart';
import '../geology/geology_screen.dart';
import '../materials/materials_screen.dart';
import '../water/water_formations_screen.dart';
import '../tourism/tourism_screen.dart';
import '../earthquake/earthquake_screen.dart';
import '../oil_gas/oil_gas_screen.dart';
import '../books/books_screen.dart';
import '../reserves/reserves_screen.dart';

class FullscreenMenuScreen extends StatelessWidget {
  const FullscreenMenuScreen({super.key});

  // Palette extracted directly from the design mockup
  static const Color _kBrownBg = Color(0xFF70392F);
  static const Color _kGoldBorder = Color(0xFFC59965);
  static const Color _kRowGrey = Color(0xFFD1D2D4);
  static const Color _kRowCream = Color(0xFFFEFCE8);
  static const Color _kNavyDivider = Color(0xFF253F8E);

  void _navigate(BuildContext context, Widget screen) {
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => screen,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: const Duration(milliseconds: 350),
      ),
    );
  }

  // Top beveled brown header banner with gold border, d_logo on the left & Saudi Vision 2030 on the right
  Widget _buildTopBanner({
    required String title,
    double height = 66,
    double fontSize = 38,
    bool isMobile = false,
  }) {
    if (isMobile) {
      final mobileLogoH = (height * 0.48).clamp(24.0, 32.0);
      return Container(
        width: double.infinity,
        constraints: BoxConstraints(minHeight: height),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: ShapeDecoration(
          color: _kBrownBg,
          shape: BeveledRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _kGoldBorder, width: 2.0),
          ),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            // Saudi Vision 2030 logo on the physical Right side (first in RTL)
            SizedBox(
              width: 52,
              child: Center(
                child: Image.asset(
                  AppAssets.saudiVisionOriginal,
                  height: mobileLogoH,
                  fit: BoxFit.contain,
                  errorBuilder: (c, e, s) => const SizedBox.shrink(),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // Centered Title on 2 readable lines
            Expanded(
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                softWrap: true,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'NotoKufi',
                  fontSize: fontSize,
                  height: 1.3,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 6),
            // d_logo on the physical Left side (last in RTL)
            SizedBox(
              width: 38,
              child: Center(
                child: Image.asset(
                  AppAssets.dLogo,
                  height: mobileLogoH,
                  fit: BoxFit.contain,
                  color: Colors.white,
                  errorBuilder: (c, e, s) => const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final logoH = (height * 0.75).clamp(34.0, 54.0);
    // Symmetric padding to ensure the title stays perfectly centered without overlapping either logo
    final sidePadding = (logoH * 1.6) + 24;

    return Container(
      width: double.infinity,
      height: height,
      decoration: ShapeDecoration(
        color: _kBrownBg,
        shape: BeveledRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _kGoldBorder, width: 2.5),
        ),
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Centered Title
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: sidePadding,
                vertical: 4,
              ),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'NotoKufi',
                      fontSize: fontSize,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // d_logo on the physical Left side
          Positioned(
            left: 20,
            top: 0,
            bottom: 0,
            child: Center(
              child: Image.asset(
                AppAssets.dLogo,
                height: logoH,
                fit: BoxFit.contain,
                color: Colors.white,
                errorBuilder: (c, e, s) => const SizedBox.shrink(),
              ),
            ),
          ),

          // Saudi Vision 2030 logo on the physical Right side
          Positioned(
            right: 20,
            top: 0,
            bottom: 0,
            child: Center(
              child: Image.asset(
                AppAssets.saudiVisionOriginal,
                height: logoH,
                fit: BoxFit.contain,
                errorBuilder: (c, e, s) => const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Beveled brown badge for "ثرواتنا من أرضنا"
  Widget _buildBadge({
    required BuildContext context,
    required String title,
    required VoidCallback onTap,
    double verticalPadding = 6,
    double fontSize = 24,
  }) {
    return Container(
      decoration: ShapeDecoration(
        color: _kBrownBg,
        shape: BeveledRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _kGoldBorder, width: 2.0),
        ),
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 6,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: BeveledRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 36,
              vertical: verticalPadding,
            ),
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: fontSize,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Row inside the 10-button table grid (Exact border design: open perimeter, double central line)
  Widget _buildGridRow({
    required BuildContext context,
    required String rightTitle,
    required VoidCallback rightOnTap,
    required String leftTitle,
    required VoidCallback leftOnTap,
    required Color bgColor,
    double height = 58,
    double fontSize = 21,
    bool isMobile = false,
  }) {
    Widget buildCell(String text, VoidCallback onTap) {
      final style = TextStyle(
        fontFamily: 'NotoKufi',
        fontSize: fontSize,
        height: isMobile ? 1.28 : null,
        fontWeight: FontWeight.bold,
        color: Colors.black,
      );
      return Expanded(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: isMobile ? 8 : 14,
                vertical: isMobile ? 6 : 4,
              ),
              alignment: Alignment.center,
              child: isMobile
                  ? Text(
                      text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      softWrap: true,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    )
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        style: style,
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: height,
      color: bgColor,
      child: Row(
        children: [
          // Right button (First column in RTL)
          buildCell(rightTitle, rightOnTap),

          // Central vertical double royal navy line
          Container(
            width: isMobile ? 8.0 : 12.5,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.symmetric(
                vertical: BorderSide(
                  color: _kNavyDivider,
                  width: isMobile ? 2.5 : 4.5,
                ),
              ),
            ),
          ),

          // Left button (Second column in RTL)
          buildCell(leftTitle, leftOnTap),
        ],
      ),
    );
  }

  // Horizontal royal navy divider between table rows
  Widget _buildRowDivider({double thickness = 4.0}) {
    return Container(
      height: thickness,
      color: _kNavyDivider,
    );
  }

  // Bottom navigation buttons
  Widget _buildBottomNavButton({
    required BuildContext context,
    required String title,
    required VoidCallback onTap,
    double width = 210,
    double height = 44,
    double fontSize = 18,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(
        color: _kBrownBg,
        shape: BeveledRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _kGoldBorder, width: 1.5),
        ),
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: BeveledRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          onTap: onTap,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: fontSize,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Subtle wallpaper background with very low opacity
            Opacity(
              opacity: 0.10,
              child: Image.asset(
                AppAssets.wallpaper5,
                fit: BoxFit.cover,
                errorBuilder: (c, e, s) => Container(color: Colors.white),
              ),
            ),

            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final W = constraints.maxWidth;
                  final H = constraints.maxHeight;
                  final isMobile = W < 600;

                  // Dynamic responsive dimensions calculated to fit any screen height cleanly:
                  final headerH = isMobile
                      ? 56.0
                      : (H * 0.10).clamp(50.0, 72.0);
                  final headerFontSize = isMobile
                      ? (W < 370 ? 11.5 : 13.0)
                      : (headerH * 0.52).clamp(24.0, 40.0);
                  final logoSize = isMobile
                      ? (H * 0.13).clamp(78.0, 108.0)
                      : (H * 0.18).clamp(65.0, 150.0);
                  final badgeVerticalPadding = (H * 0.008).clamp(3.0, 7.0);
                  final badgeFontSize = isMobile
                      ? 17.5
                      : (H * 0.035).clamp(18.0, 24.0);
                  final rowH = isMobile
                      ? (H * 0.075).clamp(54.0, 64.0)
                      : (H * 0.082).clamp(42.0, 62.0);
                  final rowFontSize = isMobile
                      ? (W < 370 ? 11.5 : 12.8)
                      : (rowH * 0.38).clamp(16.0, 22.0);
                  final dividerThick =
                      isMobile ? 2.5 : (rowH * 0.07).clamp(3.0, 4.5);
                  final bottomBtnH = (H * 0.065).clamp(36.0, 46.0);
                  final bottomBtnW =
                      (W * (isMobile ? 0.44 : 0.16)).clamp(150.0, 210.0);
                  final bottomBtnFontSize =
                      (bottomBtnH * 0.42).clamp(15.0, 19.0);
                  final vertPadding = (H * 0.012).clamp(6.0, 12.0);
                  final gapMedium = (H * 0.013).clamp(5.0, 10.0);
                  final gapLogoToBadge = (H * 0.012).clamp(6.0, 12.0);
                  final gapTableToBottom = (H * 0.018).clamp(14.0, 20.0);

                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    child: ConstrainedBox(
                      constraints:
                          BoxConstraints(minHeight: constraints.maxHeight),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: isMobile ? 12 : 24,
                            vertical: vertPadding,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              // 1. Top Beveled Banner (Wider Navbar: expands up to 1550px)
                              Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 1550),
                                  child: _buildTopBanner(
                                    title:
                                        'منصة العمري التفاعلية لعلوم الأرض والطبيعة',
                                    height: headerH,
                                    fontSize: headerFontSize,
                                    isMobile: isMobile,
                                  ),
                                ),
                              ),

                              // 2. Main Content Section (Logo + Badge + Table + Home Page Button)
                              // Responsively grouped and centered within the remaining viewport height,
                              // ensuring the Home button remains directly below the table with consistent
                              // spacing across all browser zoom levels (100%, 90%, 80%, 75%).
                              Expanded(
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 1200),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        // Circular Alamry Logo
                                        ClipOval(
                                          child: Image.asset(
                                            AppAssets.alamryLogo,
                                            width: logoSize,
                                            height: logoSize,
                                            fit: BoxFit.contain,
                                            errorBuilder: (c, e, s) =>
                                                const SizedBox.shrink(),
                                          ),
                                        ),

                                        SizedBox(height: gapLogoToBadge),

                                        // Beveled Badge: "نبذة تعريفية"
                                        _buildBadge(
                                          context: context,
                                          title: 'نبذة تعريفية',
                                          onTap: () => PdfViewerDialog.show(
                                            context,
                                            title: 'نبذة تعريفية',
                                            assetPath:
                                                'assets/books/general_books/about_platform.pdf',
                                          ),
                                          verticalPadding: badgeVerticalPadding,
                                          fontSize: badgeFontSize,
                                        ),

                                        SizedBox(height: gapMedium),

                                        // The 10 Buttons Unified Table / Grid (Exact design from mockup: open perimeter, double central line)
                                        Container(
                                          color: Colors.transparent,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              // Row 1 (Grey)
                                              _buildGridRow(
                                                context: context,
                                                rightTitle:
                                                    'جيولوجية و جيومورفولوجية المملكة',
                                                rightOnTap: () => _navigate(
                                                  context,
                                                  const GeologyScreen(),
                                                ),
                                                leftTitle:
                                                    'المعادن والثروات التعدينية',
                                                leftOnTap: () => _navigate(
                                                  context,
                                                  const MaterialsScreen(),
                                                ),
                                                bgColor: _kRowGrey,
                                                height: rowH,
                                                fontSize: rowFontSize,
                                                isMobile: isMobile,
                                              ),
                                              _buildRowDivider(
                                                thickness: dividerThick,
                                              ),

                                              // Row 2 (Cream)
                                              _buildGridRow(
                                                context: context,
                                                rightTitle:
                                                    'البترول والغاز والطاقة المتجددة',
                                                rightOnTap: () => _navigate(
                                                  context,
                                                  const OilGasScreen(),
                                                ),
                                                leftTitle:
                                                    'الموارد المائية والأودية والسدود',
                                                leftOnTap: () => _navigate(
                                                  context,
                                                  const WaterFormationsScreen(),
                                                ),
                                                bgColor: _kRowCream,
                                                height: rowH,
                                                fontSize: rowFontSize,
                                                isMobile: isMobile,
                                              ),
                                              _buildRowDivider(
                                                thickness: dividerThick,
                                              ),

                                              // Row 3 (Grey)
                                              _buildGridRow(
                                                context: context,
                                                rightTitle:
                                                    'القرى التراثية والمواقع الاثرية',
                                                rightOnTap: () => _navigate(
                                                  context,
                                                  const TourismScreen(),
                                                ),
                                                leftTitle:
                                                    'المحميات، حكاية الأرض ومخاطر الطبيعة',
                                                leftOnTap: () => _navigate(
                                                  context,
                                                  const ReservesScreen(),
                                                ),
                                                bgColor: _kRowGrey,
                                                height: rowH,
                                                fontSize: rowFontSize,
                                                isMobile: isMobile,
                                              ),
                                              _buildRowDivider(
                                                thickness: dividerThick,
                                              ),

                                              // Row 4 (Cream)
                                              _buildGridRow(
                                                context: context,
                                                rightTitle:
                                                    'استراتيجية المخاطر الطبيعية',
                                                rightOnTap: () =>
                                                    PdfViewerDialog.show(
                                                  context,
                                                  title:
                                                      'استراتيجية المخاطر الطبيعية',
                                                  assetPath:
                                                      'assets/books/general_books/hazards_strategy.pdf',
                                                ),
                                                leftTitle:
                                                    'الموسوعات والكتب والمجلة',
                                                leftOnTap: () => _navigate(
                                                  context,
                                                  const BooksScreen(),
                                                ),
                                                bgColor: _kRowCream,
                                                height: rowH,
                                                fontSize: rowFontSize,
                                                isMobile: isMobile,
                                              ),
                                              _buildRowDivider(
                                                thickness: dividerThick,
                                              ),

                                              // Row 5 (Grey)
                                              _buildGridRow(
                                                context: context,
                                                rightTitle:
                                                    'قاعدة البيانات الزلزالية',
                                                rightOnTap: () => _navigate(
                                                  context,
                                                  const EarthquakeScreen(),
                                                ),
                                                leftTitle:
                                                    'بوابة المصادر الجيومكانية',
                                                leftOnTap: () =>
                                                    PdfViewerDialog.show(
                                                  context,
                                                  title:
                                                      'بوابة المصادر الجيومكانية',
                                                  assetPath:
                                                      'assets/books/general_books/geospatial_portal.pdf',
                                                ),
                                                bgColor: _kRowGrey,
                                                height: rowH,
                                                fontSize: rowFontSize,
                                                isMobile: isMobile,
                                              ),
                                            ],
                                          ),
                                        ),

                                        SizedBox(height: gapTableToBottom),

                                        // Home Page Navigation Button: "صفحة البداية"
                                        _buildBottomNavButton(
                                          context: context,
                                          title: 'صفحة البداية',
                                          onTap: () {
                                            if (Navigator.of(context).canPop()) {
                                              Navigator.of(context).pop();
                                            } else {
                                              _navigate(
                                                context,
                                                const StartScreen(),
                                              );
                                            }
                                          },
                                          width: bottomBtnW,
                                          height: bottomBtnH,
                                          fontSize: bottomBtnFontSize,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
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
          ],
        ),
      ),
    );
  }
}
