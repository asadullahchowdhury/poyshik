import 'package:flutter/services.dart';

/// The phone's maker and shortcuts to Android settings screens (see
/// MainActivity.kt). Every call is safe where the channel is missing
/// (tests, other platforms): it just reports nothing or false.
class SystemSettings {
  SystemSettings._();

  static const _channel = MethodChannel('poyshik/system');

  /// Makers known to stop apps' alarms while the app is closed, unless the
  /// user allows Autostart or lifts battery limits for it.
  static const strictMakers = {
    'xiaomi',
    'redmi',
    'poco',
    'oppo',
    'realme',
    'oneplus',
    'vivo',
    'iqoo',
    'huawei',
    'honor',
    'infinix',
    'tecno',
    'itel',
  };

  static Future<T?> _call<T>(String method) async {
    try {
      return await _channel.invokeMethod<T>(method);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// e.g. "Xiaomi"; empty when unknown.
  static Future<String> manufacturer() async =>
      (await _call<String>('manufacturer')) ?? '';

  static Future<bool> openAppSettings() async =>
      (await _call<bool>('openAppSettings')) ?? false;

  static Future<bool> openNotificationSettings() async =>
      (await _call<bool>('openNotificationSettings')) ?? false;

  /// True if the maker's Autostart screen opened; otherwise App info did.
  static Future<bool> openAutostart() async =>
      (await _call<bool>('openAutostart')) ?? false;
}
