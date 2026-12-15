import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'map_shell.dart';

void setWebStyleJSON(String domId, String styleJsonStr) {}

void flyToWeb(String domId, double lng, double lat, double zoom) {}

void addMarkerWeb(String domId, double lng, double lat, String iconUrl, String markerId, VoidCallback onTap) {}

void clearMarkersWeb(String domId) {}
void setMarkersBatchWeb(String domId, String markersJsonStr, void Function(String markerId) onTap) {}
void loadAllValleysWeb(String domId, String valleysJsonStr, String? selectedValleyKey) {}

void addGeoJsonLineLayerWeb(String domId, String sourceId, String layerId,
    String geoJsonString, String colorHex, double lineWidth) {}

void clearGeoJsonLineLayersWeb(
    String domId, List<String> layerIds, List<String> sourceIds) {}

void updateValleyColorsWeb(String domId, String selectedValleyKey) {}

void updateDamMarkersWeb(String domId, String selectedDamName) {}

void registerFormationPolygonCallback(void Function(String layerKey)? callback) {}

void registerValleyLineCallback(void Function(String layerKey)? callback) {}

void loadReservesWeb(String domId, String geoJsonString, String? selectedReserveId) {}
void selectReserveWeb(String domId, String? selectedReserveId) {}
void fitBoundsWeb(String domId, double minLng, double minLat, double maxLng, double maxLat, double padding) {}
void registerReservePolygonCallback(void Function(String reserveId)? callback) {}


void setModalOpenWeb(bool isOpen) {}

void setSidebarWidthWeb(double width) {}

void registerSidebarScrollCallback(void Function(double deltaY)? callback) {}


Widget buildPlatformMapWidget({
  required String viewId,
  required double initialLongitude,
  required double initialLatitude,
  required double initialZoom,
  String? initialStyleAsset,
  required void Function(MapShellController controller) onMapReady,
  required void Function(double zoom, double lat) onCameraChange,
}) {
  return MapWidget(
    key: ValueKey('mapbox_mobile_$viewId'),
    styleUri: MapboxStyles.SATELLITE_STREETS,
    cameraOptions: CameraOptions(
      center: Point(coordinates: Position(initialLongitude, initialLatitude)),
      zoom: initialZoom,
      pitch: 0.0,
      bearing: 0.0,
    ),
    onMapCreated: (mapboxMap) async {
      final controller = MapShellController();
      controller.mapboxMap = mapboxMap;

      final styleAsset = (initialStyleAsset != null && initialStyleAsset.isNotEmpty)
          ? initialStyleAsset
          : 'assets/maps/saudi_geo/sahel.json';
      await controller.setStyleFromAsset(styleAsset);

      try {
        await mapboxMap.style.setProjection(StyleProjection(name: StyleProjectionName.globe));
      } catch (_) {}

      try {
        controller.pointAnnotationManager = await mapboxMap.annotations.createPointAnnotationManager();
      } catch (_) {}

      onMapReady(controller);
    },
    onCameraChangeListener: (data) {},
  );
}
