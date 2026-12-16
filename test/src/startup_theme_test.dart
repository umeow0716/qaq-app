import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qaq_app/src/providers/app_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final provider = AppProvider.instance;

  test('manual startup theme takes precedence over system brightness', () async {
    binding.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(binding.platformDispatcher.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({'theme_mode': 'manual', 'theme': 'dark'});
    await provider.checkTheme();
    expect(provider.themeMode, ThemeMode.dark);
    await provider.setFollowSystemTheme(true);
    expect(provider.themeMode, ThemeMode.system);
    expect(provider.isDarkTheme, isFalse);
  });

  test('startup keeps legacy manual themes and follows the system on fresh installs', () async {
    binding.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(binding.platformDispatcher.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({'theme': 'light'});
    await provider.checkTheme();
    expect(provider.themeMode, ThemeMode.light);
    for (final values in [
      <String, Object>{},
      {'theme_mode': 'auto', 'theme': 'light'},
    ]) {
      SharedPreferences.setMockInitialValues(values);
      await provider.checkTheme();
      expect(provider.themeMode, ThemeMode.system);
      expect(provider.isDarkTheme, isTrue);
    }
  });
}
