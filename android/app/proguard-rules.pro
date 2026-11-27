# Flutter Wrapper & Plugins
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# Firebase
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**

# Google Play Services & Maps
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**

# Bluetooth thermal printer & hardware
-dontwarn com.blue_thermal_printer.**
-keep class com.blue_thermal_printer.** { *; }

# Barcode / ML Kit
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**

# Multidex
-keep class androidx.multidex.** { *; }

# Coroutines / Desugaring
-dontwarn kotlinx.coroutines.**
