import 'package:flutter/services.dart';

/// Copies [text] to the system clipboard on native/VM platforms.
Future<bool> copyTextToClipboardWithFallback(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}
