import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import '../theme/app_theme.dart';
import '../constants/app_assets.dart';
import 'map_scale_bar.dart';
import 'map_view_platform.dart';

class AppPointAnnotationClickListener extends OnPointAnnotationClickListener {
  final void Function(PointAnnotation annotation) onClick;
  AppPointAnnotationClickListener(this.onClick);

  @override
  void onPointAnnotationClick(PointAnnotation annotation) {
    onClick(annotation);
  }
}

class MapShellController {
  final String? webDomId;
  MapboxMap? mapboxMap;
  PointAnnotationManager? pointAnnotationManager;

  MapShellController({this.webDomId});

  Future<void> setStyleFromAsset(String assetPath) async {
    try {
      final styleJson = await rootBundle.loadString(assetPath);
      if (kIsWeb && webDomId != null) {
        setWebStyleJSON(webDomId!, styleJson);
      } else if (mapboxMap != null) {
        await mapboxMap!.style.setStyleJSON(styleJson);
        try {
          await mapboxMap!.style
              .setProjection(StyleProjection(name: StyleProjectionName.globe));
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Error loading style asset $assetPath: $e');
    }
  }

  Future<void> flyTo({
    required double latitude,
    required double longitude,
    double? zoom,
    double? pitch,
    double? bearing,
  }) async {
    if (kIsWeb && webDomId != null) {
      flyToWeb(webDomId!, longitude, latitude, zoom ?? 6.0);
    } else if (mapboxMap != null) {
      await mapboxMap!.flyTo(
        CameraOptions(
          center: Point(coordinates: Position(longitude, latitude)),
          zoom: zoom,
          pitch: pitch,
          bearing: bearing,
        ),
        MapAnimationOptions(duration: 1000),
      );
    }
  }

  void addWebMarker({
    required double latitude,
    required double longitude,
    required String iconAsset,
    required String id,
    required VoidCallback onTap,
  }) {
    if (kIsWeb && webDomId != null) {
      // Flutter Web serves bundled assets under 'assets/<asset-path>'
      // e.g. 'assets/images/oil_marker.png' → 'assets/assets/images/oil_marker.png'
      final webUrl =
          iconAsset.startsWith('assets/') ? 'assets/$iconAsset' : iconAsset;
      addMarkerWeb(webDomId!, longitude, latitude, webUrl, id, onTap);
    }
  }

  void clearWebMarkers() {
    if (kIsWeb && webDomId != null) {
      clearMarkersWeb(webDomId!);
    }
  }

  void setWebMarkersBatch(
      String markersJsonStr, void Function(String markerId) onTap) {
    if (kIsWeb && webDomId != null) {
      setMarkersBatchWeb(webDomId!, markersJsonStr, onTap);
    }
  }

  void loadAllValleys(String valleysJsonStr, String? selectedValleyKey) {
    if (kIsWeb && webDomId != null) {
      loadAllValleysWeb(webDomId!, valleysJsonStr, selectedValleyKey);
    }
  }

  void loadReserves({required String geoJsonString, String? selectedReserveId}) {
    if (kIsWeb && webDomId != null) {
      loadReservesWeb(webDomId!, geoJsonString, selectedReserveId);
    }
  }

  void selectReserve(String? selectedReserveId) {
    if (kIsWeb && webDomId != null) {
      selectReserveWeb(webDomId!, selectedReserveId);
    }
  }

  void fitBounds({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    double padding = 80,
  }) {
    if (kIsWeb && webDomId != null) {
      fitBoundsWeb(webDomId!, minLng, minLat, maxLng, maxLat, padding);
    } else {
      flyTo(
        latitude: (minLat + maxLat) / 2,
        longitude: (minLng + maxLng) / 2,
        zoom: 7.0,
      );
    }
  }

  /// Adds a GeoJSON line layer to the map (for valley lines).
  /// [sourceId] & [layerId] must be unique per valley.
  /// [geoJsonString] is the raw GeoJSON content.
  /// [colorHex] e.g. '#1aa33f'.
  Future<void> addGeoJsonLineLayer({
    required String sourceId,
    required String layerId,
    required String geoJsonString,
    required String colorHex,
    double lineWidth = 3.0,
  }) async {
    if (kIsWeb && webDomId != null) {
      addGeoJsonLineLayerWeb(
          webDomId!, sourceId, layerId, geoJsonString, colorHex, lineWidth);
    } else if (mapboxMap != null) {
      try {
        final style = mapboxMap!.style;
        // Remove existing layer/source if present
        try {
          await style.removeStyleLayer(layerId);
        } catch (_) {}
        try {
          await style.removeStyleSource(sourceId);
        } catch (_) {}
        await style.addSource(GeoJsonSource(id: sourceId, data: geoJsonString));
        final hexClean = colorHex.replaceFirst('#', '');
        final int colorInt = int.parse('FF$hexClean', radix: 16);
        await style.addLayer(LineLayer(
          id: layerId,
          sourceId: sourceId,
          lineColor: colorInt,
          lineWidth: lineWidth,
          lineCap: LineCap.ROUND,
          lineJoin: LineJoin.ROUND,
        ));
      } catch (e) {
        debugPrint('addGeoJsonLineLayer error: $e');
      }
    }
  }

  /// Updates valley lines colors: selected is red (#FF0000), others are blue (#0000FF).
  Future<void> updateValleyColors(
      List<String> valleyKeys, String selectedValleyKey) async {
    if (kIsWeb && webDomId != null) {
      updateValleyColorsWeb(webDomId!, selectedValleyKey);
    } else if (mapboxMap != null) {
      final style = mapboxMap!.style;
      for (final key in valleyKeys) {
        try {
          final isSelected = (key == selectedValleyKey);
          final colorInt = isSelected ? 0xFFFF0000 : 0xFF0000FF;
          await style.updateLayer(LineLayer(
            id: key,
            sourceId: 'source-$key',
            lineColor: colorInt,
            lineWidth: isSelected ? 4.5 : 3.0,
            lineCap: LineCap.ROUND,
            lineJoin: LineJoin.ROUND,
          ));
        } catch (_) {}
      }
    }
  }

  /// Updates dam marker icons on web (red for selected, blue for others).
  void updateDamMarkersWebOnly(String selectedDamName) {
    if (kIsWeb && webDomId != null) {
      updateDamMarkersWeb(webDomId!, selectedDamName);
    }
  }

  /// Removes all GeoJSON line layers/sources by their IDs.
  Future<void> clearGeoJsonLineLayers(
      List<String> layerIds, List<String> sourceIds) async {
    if (kIsWeb && webDomId != null) {
      clearGeoJsonLineLayersWeb(webDomId!, layerIds, sourceIds);
    } else if (mapboxMap != null) {
      for (final id in layerIds) {
        try {
          await mapboxMap!.style.removeStyleLayer(id);
        } catch (_) {}
      }
      for (final id in sourceIds) {
        try {
          await mapboxMap!.style.removeStyleSource(id);
        } catch (_) {}
      }
    }
  }
}

class MapShell extends StatefulWidget {
  final String title;
  final VoidCallback? onBriefPressed;
  final String briefButtonText;
  final Widget sidebarContent;
  final String? initialStyleAsset;
  final bool isLoading;
  final void Function(MapShellController controller)? onMapCreated;
  final double initialLatitude;
  final double initialLongitude;
  final double initialZoom;
  final double sidebarWidth;

  const MapShell({
    super.key,
    required this.title,
    this.onBriefPressed,
    this.briefButtonText = 'مقدمة',
    required this.sidebarContent,
    this.initialStyleAsset = 'assets/maps/saudi_geo/sahel.json',
    this.isLoading = false,
    this.onMapCreated,
    this.initialLatitude = 24.694291,
    this.initialLongitude = 47.189224,
    this.initialZoom = 4.3,
    this.sidebarWidth = 350,
  });

  @override
  State<MapShell> createState() => _MapShellState();
}

class _MapShellState extends State<MapShell> {
  MapShellController? _controller;
  double _currentZoom = 4.3;
  double _currentLat = 24.694291;
  late final String _viewId;
  late final ScrollController _sidebarScrollController;
  bool _isMobileSidebarOpen = true;
  double? _lastReportedSidebarWidth;

  @override
  void initState() {
    super.initState();
    _currentZoom = widget.initialZoom;
    _currentLat = widget.initialLatitude;
    _viewId = widget.title.hashCode.abs().toString();
    _sidebarScrollController = ScrollController();
    registerSidebarScrollCallback((deltaY) {
      if (mounted && _sidebarScrollController.hasClients) {
        final isMobile = MediaQuery.sizeOf(context).width < 600;
        if (isMobile && !_isMobileSidebarOpen) {
          return;
        }
        // Do not scroll background sidebar if a modal dialog or popup is currently active
        final route = ModalRoute.of(context);
        if (route != null && !route.isCurrent) {
          return;
        }
        final double target = (_sidebarScrollController.offset + deltaY)
            .clamp(0.0, _sidebarScrollController.position.maxScrollExtent);
        _sidebarScrollController.jumpTo(target);
      }
    });
  }

  void _syncWebSidebarWidth(double width) {
    if (_lastReportedSidebarWidth == width) return;
    _lastReportedSidebarWidth = width;
    setSidebarWidthWeb(width);
  }

  @override
  void dispose() {
    setSidebarWidthWeb(0.0);
    _controller?.clearWebMarkers();
    registerSidebarScrollCallback(null);
    _sidebarScrollController.dispose();
    super.dispose();
  }

  void _resetZoom() {
    _controller?.flyTo(
      latitude: widget.initialLatitude,
      longitude: widget.initialLongitude,
      zoom: widget.initialZoom,
      pitch: 0.0,
      bearing: 0.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B19),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 600;
            final showSidebar = !isMobile || _isMobileSidebarOpen;
            final effectiveSidebarWidth = isMobile
                ? (constraints.maxWidth * 0.52)
                    .clamp(240.0, widget.sidebarWidth)
                : widget.sidebarWidth;
            final double activeSidebarWidth =
                showSidebar ? effectiveSidebarWidth : 0.0;
            if (_lastReportedSidebarWidth != activeSidebarWidth) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _syncWebSidebarWidth(activeSidebarWidth);
              });
            }
            final topInset =
                (isMobile ? MediaQuery.paddingOf(context).top : 0.0) + 16.0;

            return Stack(
              children: [
                // Platform-specific 3D Globe Map fills the full screen behind the UI
                Positioned.fill(
                  child: buildPlatformMapWidget(
                    viewId: _viewId,
                    initialLongitude: widget.initialLongitude,
                    initialLatitude: widget.initialLatitude,
                    initialZoom: widget.initialZoom,
                    initialStyleAsset: widget.initialStyleAsset,
                    onMapReady: (ctrl) {
                      _controller = ctrl;
                      if (widget.onMapCreated != null) {
                        widget.onMapCreated!(ctrl);
                      }
                    },
                    onCameraChange: (zoom, lat) {
                      if (mounted) {
                        setState(() {
                          _currentZoom = zoom;
                          _currentLat = lat;
                        });
                      }
                    },
                  ),
                ),

                // Map Scale Bar
                IgnorePointer(
                  child: MapScaleBar(
                    zoom: _currentZoom,
                    latitude: _currentLat,
                    alignment: Alignment.topLeft,
                    padding: EdgeInsets.only(left: 16, top: topInset),
                  ),
                ),

                // Floating Action Buttons (Menu on closed mobile + Home + Reset Zoom)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  right: (showSidebar ? effectiveSidebarWidth : 0.0) + 8,
                  top: topInset,
                  child: Column(
                    children: [
                      if (isMobile && !showSidebar) ...[
                        FloatingActionButton(
                          heroTag: 'fab_menu_${widget.title}',
                          tooltip: 'فتح القائمة',
                          onPressed: () =>
                              setState(() => _isMobileSidebarOpen = true),
                          backgroundColor: AppColors.primaryBrown,
                          elevation: 2,
                          child: const Icon(
                            Icons.menu_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      FloatingActionButton(
                        heroTag: 'fab_home_${widget.title}',
                        onPressed: () => Navigator.of(context).pop(),
                        backgroundColor: AppColors.primaryBrown,
                        elevation: 2,
                        child: Image.asset(
                          AppAssets.home,
                          width: 28,
                          height: 28,
                          color: Colors.white,
                          errorBuilder: (c, e, s) =>
                              const Icon(Icons.home, color: Colors.white),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FloatingActionButton(
                        heroTag: 'fab_zoom_${widget.title}',
                        onPressed: _resetZoom,
                        backgroundColor: AppColors.primaryBrown,
                        elevation: 2,
                        child: Image.asset(
                          AppAssets.zoom,
                          width: 26,
                          height: 26,
                          color: Colors.white,
                          errorBuilder: (c, e, s) => const Icon(
                              Icons.zoom_out_map,
                              color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),

                // Right-side Sidebar matching Android activity_*.xml
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  right: showSidebar ? 0.0 : -effectiveSidebarWidth,
                  top: 0,
                  bottom: 0,
                  width: effectiveSidebarWidth,
                  child: IgnorePointer(
                    ignoring: !showSidebar,
                    child: Container(
                      decoration: BoxDecoration(
                        image: const DecorationImage(
                          image: AssetImage(AppAssets.wallpaper),
                          fit: BoxFit.cover,
                        ),
                        boxShadow: showSidebar
                            ? [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.35),
                                  blurRadius: 16,
                                  offset: const Offset(-4, 0),
                                ),
                              ]
                            : null,
                      ),
                      child: SafeArea(
                        child: Column(
                          children: [
                            if (isMobile)
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 16, 16, 12),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            widget.title,
                                            textAlign: TextAlign.start,
                                            style: const TextStyle(
                                              fontFamily: 'NotoKufi',
                                              fontSize: 21,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textBlack,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Tooltip(
                                      message: 'إغلاق القائمة',
                                      child: Material(
                                        color: AppColors.primaryBrown,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(11),
                                          side: BorderSide(
                                            color: Colors.white
                                                .withValues(alpha: 0.7),
                                            width: 1.2,
                                          ),
                                        ),
                                        elevation: 2,
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(11),
                                          onTap: () => setState(() =>
                                              _isMobileSidebarOpen = false),
                                          child: const SizedBox(
                                            width: 34,
                                            height: 34,
                                            child: Icon(
                                              Icons.close_rounded,
                                              color: Colors.white,
                                              size: 19,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else ...[
                              const SizedBox(height: 30),
                              // Title
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    widget.title,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontFamily: 'NotoKufi',
                                      fontSize: 30,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textBlack,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],

                            // Sidebar scrollable content (unified scroll view for all buttons)
                            Expanded(
                              child: Scrollbar(
                                controller: _sidebarScrollController,
                                thumbVisibility: true,
                                interactive: true,
                                radius: const Radius.circular(8),
                                thickness: 8.0,
                                child: SingleChildScrollView(
                                  controller: _sidebarScrollController,
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.only(bottom: 60),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (widget.onBriefPressed != null) ...[
                                        Container(
                                          width: double.infinity,
                                          height: 70,
                                          margin: const EdgeInsets.only(
                                              left: 21, right: 21, bottom: 16),
                                          decoration: BoxDecoration(
                                            color: AppColors.mainMenuBtnBg,
                                            borderRadius: BorderRadius.circular(
                                                AppColors.borderRadius),
                                            border: Border.all(
                                                color: Colors.white
                                                    .withOpacity(0.8),
                                                width: 1.5),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black
                                                    .withOpacity(0.12),
                                                blurRadius: 6,
                                                offset: const Offset(0, 3),
                                              ),
                                            ],
                                          ),
                                          child: Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                      AppColors.borderRadius),
                                              onTap: widget.onBriefPressed,
                                              child: Center(
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    widget.briefButtonText,
                                                    style: const TextStyle(
                                                      fontFamily: 'NotoKufi',
                                                      fontSize: 25,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          AppColors.textBlack,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                      widget.sidebarContent,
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
                ),

                // Loading overlay
                if (widget.isLoading)
                  Container(
                    color: Colors.black.withOpacity(0.25),
                    child: const Center(
                      child: CircularProgressIndicator(
                        color: AppColors.primaryBrown,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
