# R8/ProGuard rules for LeSgo release builds.
# Flutter's embedding and every plugin used here ship their own consumer rules; these cover
# the generic gaps. If a plugin ever breaks only in release, add its keep rule here rather
# than disabling minification.

# Keep metadata that reflection/serialization (Gson-style plugins, Firebase) relies on.
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod, Exceptions, SourceFile, LineNumberTable

# Flutter deferred-components reference Play Core, which is not bundled.
-dontwarn com.google.android.play.core.**

# Keep stack traces readable in Crashlytics/Play after obfuscation.
-renamesourcefileattribute SourceFile
