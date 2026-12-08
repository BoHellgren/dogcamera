# Keep TensorFlow Lite GPU classes
-keep class org.tensorflow.lite.gpu.** { *; }
-dontwarn org.tensorflow.lite.gpu.**

# Additional TensorFlow Lite rules (if needed)
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**

# MediaPipe uses JNI and runtime lookups that R8 cannot infer from Java calls.
# Retain its interfaces and generated options in optimized release builds.
-keep class com.google.mediapipe.** { *; }

# Protobuf Lite schemas look up generated fields by their original names.
# Without this, release initialization fails with "Field platform_ ... not found".
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageLite {
    <fields>;
}

# Optional MediaPipe profiling and graph-template types are not bundled.
# Dog Camera uses neither API. Suppress only these R8-reported references.
-dontwarn com.google.mediapipe.proto.CalculatorProfileProto$CalculatorProfile
-dontwarn com.google.mediapipe.proto.GraphTemplateProto$CalculatorGraphTemplate

# MediaPipe Graph initializes a Flogger logger via stack-based caller lookup.
# R8 inlining/renaming breaks that lookup ("no caller found on the stack").
-keep class com.google.common.flogger.** { *; }
-keepattributes SourceFile,LineNumberTable,EnclosingMethod,InnerClasses
