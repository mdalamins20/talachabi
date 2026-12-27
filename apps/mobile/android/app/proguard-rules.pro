# Talachabi Android ProGuard / R8 Rules (Hardened Anti-Reverse-Engineering)

# Aggressive R8/ProGuard optimization & package flattening
-optimizationpasses 5
-allowaccessmodification
-repackageclasses 'o'
-renamesourcefileattribute SourceFile
-keepattributes SourceFile,LineNumberTable

# Strip all Android Log calls in release builds as defense-in-depth
# (Talachabi source already has zero secret logging).
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int d(...);
    public static int i(...);
    public static int w(...);
    public static int e(...);
    public static int wtf(...);
}

# Preserve Flutter engine and native JNI/FFI bindings (libsodium)
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep MainActivity, QrCaptureActivity, AutofillService, and FileProvider intact
-keep class com.talachabi.talachabi.MainActivity { *; }
-keep class com.talachabi.talachabi.TalachabiQrCaptureActivity { *; }
-keep class com.talachabi.talachabi.autofill.TalachabiAutofillService { *; }
-keep class androidx.core.content.FileProvider { *; }

# Keep AndroidX Autofill inline suggestion classes
-keep class androidx.autofill.** { *; }

# Keep ZXing Embedded QR scanner classes intact under R8
-keep class com.journeyapps.barcodescanner.** { *; }
-keep class com.google.zxing.** { *; }
-dontwarn com.journeyapps.barcodescanner.**

# Keep Google Sign-In & Firebase Auth classes invoked via reflection
-keep class com.google.firebase.auth.** { *; }
-keep class com.google.android.gms.auth.** { *; }
-dontwarn com.google.android.gms.**
-dontwarn com.google.firebase.**

# Silence R8 missing-class errors for unused Flutter Play Store deferred-component stubs
-dontwarn com.google.android.play.core.**
