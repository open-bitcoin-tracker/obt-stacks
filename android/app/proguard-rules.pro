# Keep the Android activity entry point.
-keep class com.openbitcointracker.app.MainActivity { *; }

# Flutter references optional Play Core deferred-component classes that are not
# bundled when deferred components are unused.
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
