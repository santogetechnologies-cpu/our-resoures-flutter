// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'package:flutter/services.dart';

/// Copies [text] using `navigator.clipboard.writeText()` on Web browsers,
/// with a `document.execCommand('copy')` textarea fallback for older or
/// restricted mobile/desktop browsers, and Flutter's [Clipboard.setData].
Future<bool> copyTextToClipboardWithFallback(String text) async {
  try {
    final clipboard = html.window.navigator.clipboard;
    if (clipboard != null) {
      await clipboard.writeText(text);
      return true;
    }
  } catch (_) {
    // Fall back to execCommand when Clipboard API is unavailable or blocked.
  }

  try {
    final textarea = html.TextAreaElement()
      ..value = text
      ..setAttribute('readonly', '')
      ..style.position = 'fixed'
      ..style.top = '-9999px'
      ..style.left = '-9999px'
      ..style.opacity = '0';
    html.document.body?.append(textarea);
    textarea.focus();
    textarea.select();
    textarea.setSelectionRange(0, text.length);
    final copied = html.document.execCommand('copy');
    textarea.remove();
    if (copied) return true;
  } catch (_) {}

  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}
