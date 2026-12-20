# Flutter & JNI / flutter_rust_bridge native entry points
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class dev.nearshare.near_share.** { *; }

# Keep JNI methods loaded by flutter_rust_bridge / libns_bridge.so
-keepclasseswithmembernames class * {
    native <methods>;
}

# Google Tink crypto reflection used by flutter_secure_storage on Android
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.errorprone.annotations.**

# Flutter deferred components optional Play Core references under R8 strict mode
-dontwarn com.google.android.play.core.**
