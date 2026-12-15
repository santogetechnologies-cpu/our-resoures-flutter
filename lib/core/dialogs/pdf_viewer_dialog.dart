import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import '../widgets/geospatial_doc_viewer_platform.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import '../theme/app_theme.dart';
import '../widgets/map_view_platform.dart';

class PdfViewerDialog extends StatefulWidget {
  final String title;
  final String assetPath;
  final Widget? continuationWidget;
  final PdfPageLayoutMode pageLayoutMode;

  const PdfViewerDialog({
    super.key,
    required this.title,
    required this.assetPath,
    this.continuationWidget,
    this.pageLayoutMode = PdfPageLayoutMode.continuous,
  });

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String assetPath,
    Widget? continuationWidget,
    PdfPageLayoutMode pageLayoutMode = PdfPageLayoutMode.continuous,
  }) async {
    setModalOpenWeb(true);
    try {
      await showDialog(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => PdfViewerDialog(
          title: title,
          assetPath: assetPath,
          continuationWidget: continuationWidget,
          pageLayoutMode: pageLayoutMode,
        ),
      );
    } finally {
      setModalOpenWeb(false);
    }
  }

  @override
  State<PdfViewerDialog> createState() => _PdfViewerDialogState();
}

class _PdfViewerDialogState extends State<PdfViewerDialog> {
  late PdfViewerController _pdfViewerController;
  late PdfPageLayoutMode _layoutMode;
  Uint8List? _pdfBytes;
  String? _remotePdfUrl;
  int _pageCount = 0;
  int _currentPage = 1;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _pdfViewerController = PdfViewerController();
    _layoutMode = widget.pageLayoutMode;
    _loadPdfData();
  }

  Future<void> _loadPdfData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _pdfBytes = null;
      _remotePdfUrl = null;
    });

    try {
      final ByteData data = await rootBundle.load(widget.assetPath);
      final Uint8List bytes = data.buffer.asUint8List();
      if (mounted) {
        setState(() {
          _pdfBytes = bytes;
          _isLoading = false;
        });
      }
    } catch (_) {
      // Fallback to remote HTTPS asset URL when PDFs are excluded from the bundle.
      final normalized = widget.assetPath.startsWith('/')
          ? widget.assetPath.substring(1)
          : widget.assetPath;
      final isLocalWeb = kIsWeb &&
          (Uri.base.host == 'localhost' || Uri.base.host == '127.0.0.1');
      final remoteUrl = normalized.startsWith('http')
          ? normalized
          : (kIsWeb && !isLocalWeb
              ? 'assets/$normalized'
              : 'https://webapp.alamrigeo.com/assets/$normalized');
      if (mounted) {
        setState(() {
          _remotePdfUrl = remoteUrl;
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _pdfViewerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final isGeospatial = widget.title.contains('الجيومكانية');
    final dialogWidth = isGeospatial
        ? (size.width * 0.95).clamp(650.0, 1350.0)
        : (widget.continuationWidget != null
            ? (size.width * 0.92).clamp(520.0, 1180.0)
            : (size.width * 0.85).clamp(480.0, 1100.0));
    final dialogHeight = isGeospatial
        ? (size.height * 0.95).clamp(520.0, 1050.0)
        : (widget.continuationWidget != null
            ? (size.height * 0.95).clamp(480.0, 980.0)
            : (size.height * 0.92).clamp(400.0, 950.0));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppColors.borderRadius),
        ),
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Container(
          width: dialogWidth,
          height: dialogHeight,
          decoration: BoxDecoration(
            color: const Color(0xFFFAF6EE),
            borderRadius: BorderRadius.circular(AppColors.borderRadius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.40),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
            border: Border.all(color: AppColors.borderBrown.withOpacity(0.5), width: 1.2),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Row: Title & Close 'X' Button
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        fontFamily: 'NotoKufi',
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.solidBrown,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.grey.withOpacity(0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.close, size: 22, color: AppColors.textDark),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Divider(color: AppColors.borderBrown, thickness: 1.5),
              const SizedBox(height: 8),

              // Controls Bar (Zoom + Page count)
              if (!widget.title.contains('الجيومكانية')) ...[
                Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: AppColors.primaryBrown.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderBrown.withOpacity(0.3)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Page indicator & navigation buttons
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_forward_ios, color: AppColors.solidBrown, size: 16),
                          tooltip: 'الصفحة السابقة',
                          visualDensity: VisualDensity.compact,
                          onPressed: _currentPage > 1
                              ? () => _pdfViewerController.previousPage()
                              : null,
                        ),
                        Text(
                          _pageCount > 0
                              ? 'الصفحة $_currentPage من $_pageCount'
                              : (_isLoading ? 'جاري قراءة وتحميل المستند...' : 'المستند جاهز'),
                          style: const TextStyle(
                            fontFamily: 'NotoKufi',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.darkBrown,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.arrow_back_ios, color: AppColors.solidBrown, size: 16),
                          tooltip: 'الصفحة التالية',
                          visualDensity: VisualDensity.compact,
                          onPressed: _currentPage < _pageCount
                              ? () => _pdfViewerController.nextPage()
                              : null,
                        ),
                      ],
                    ),

                    // Controls: Layout Toggle (Scroll Down vs Single) + Zoom
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(
                            _layoutMode == PdfPageLayoutMode.continuous
                                ? Icons.view_agenda_outlined
                                : Icons.view_carousel_outlined,
                            color: AppColors.solidBrown,
                            size: 22,
                          ),
                          tooltip: _layoutMode == PdfPageLayoutMode.continuous
                              ? 'وضع التمرير لأسفل (مفعّل) - انقر لعرض صفحة واحدة'
                              : 'وضع صفحة واحدة (مفعّل) - انقر للتمرير لأسفل',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            setState(() {
                              _layoutMode = _layoutMode == PdfPageLayoutMode.continuous
                                  ? PdfPageLayoutMode.single
                                  : PdfPageLayoutMode.continuous;
                            });
                          },
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          icon: const Icon(Icons.zoom_in, color: AppColors.solidBrown, size: 22),
                          tooltip: 'تكبير',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            _pdfViewerController.zoomLevel =
                                (_pdfViewerController.zoomLevel + 0.25).clamp(1.0, 3.0);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.zoom_out, color: AppColors.solidBrown, size: 22),
                          tooltip: 'تصغير',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            _pdfViewerController.zoomLevel =
                                (_pdfViewerController.zoomLevel - 0.25).clamp(1.0, 3.0);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              ],

              // Main PDF Viewer Area
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderBrown.withOpacity(0.4)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.06),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _buildViewerContent(),
                ),
              ),

              if (widget.continuationWidget != null) ...[
                const SizedBox(height: 10),
                widget.continuationWidget!,
              ],

              const SizedBox(height: 14),

              // Bottom Close Button matching standard dialogs
              Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBrown,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 11),
                  ),
                  child: const Text(
                    'إغلاق',
                    style: TextStyle(
                      fontFamily: 'NotoKufi',
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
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

  Widget _buildViewerContent() {
    if (widget.title.contains('الجيومكانية') && kIsWeb) {
      return buildGeospatialDocViewerPlatform(
        pdfAssetPath: 'assets/books/general_books/geospatial_portal.pdf',
        xlsxAssetPath: 'assets/data/geospatial_am_my3.xlsx',
      );
    }
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppColors.solidBrown),
            SizedBox(height: 14),
            Text(
              'جاري تحميل وتجهيز الكتاب...',
              style: TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.textDark,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'NotoKufi',
                  fontSize: 15,
                  color: AppColors.textDark,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadPdfData,
                icon: const Icon(Icons.refresh),
                label: const Text('إعادة المحاولة'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.solidBrown,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_pdfBytes == null && _remotePdfUrl == null) {
      return const SizedBox.shrink();
    }

    void onDocLoaded(PdfDocumentLoadedDetails details) {
      if (mounted) {
        setState(() {
          _pageCount = details.document.pages.count;
        });
      }
    }

    void onPageChange(PdfPageChangedDetails details) {
      if (mounted) {
        setState(() {
          _currentPage = details.newPageNumber;
        });
      }
    }

    void onDocFailed(PdfDocumentLoadFailedDetails details) {
      if (mounted) {
        setState(() {
          _errorMessage = 'تعذر فتح ملف الكتاب: ${details.description}';
        });
      }
    }

    if (_remotePdfUrl != null) {
      return SfPdfViewer.network(
        _remotePdfUrl!,
        controller: _pdfViewerController,
        pageLayoutMode: _layoutMode,
        scrollDirection: PdfScrollDirection.vertical,
        canShowScrollHead: true,
        canShowScrollStatus: true,
        enableDoubleTapZooming: true,
        enableTextSelection: false,
        interactionMode: PdfInteractionMode.pan,
        pageSpacing: 8.0,
        onDocumentLoaded: onDocLoaded,
        onPageChanged: onPageChange,
        onDocumentLoadFailed: onDocFailed,
      );
    }

    return SfPdfViewer.memory(
      _pdfBytes!,
      controller: _pdfViewerController,
      pageLayoutMode: _layoutMode,
      scrollDirection: PdfScrollDirection.vertical,
      canShowScrollHead: true,
      canShowScrollStatus: true,
      enableDoubleTapZooming: true,
      enableTextSelection: false,
      interactionMode: PdfInteractionMode.pan,
      pageSpacing: 8.0,
      onDocumentLoaded: onDocLoaded,
      onPageChanged: onPageChange,
      onDocumentLoadFailed: onDocFailed,
    );
  }
}
