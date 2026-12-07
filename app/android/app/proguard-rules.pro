# Keep Google Play Services ML Kit Code Scanner internals for R8 release builds
-keep class com.google.android.gms.internal.mlkit_code_scanner.** { *; }
-keep class com.google.mlkit.vision.codescanner.** { *; }
-keep class com.google.mlkit.vision.barcode.** { *; }
-keep class com.google.android.gms.common.** { *; }
-keep class dev.airdraft.airdraft_app.** { *; }
-dontwarn okhttp3.**
-dontwarn okio.**
