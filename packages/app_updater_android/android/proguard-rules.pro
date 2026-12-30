# ==============================================================================
# Brick VPN - packages/app_updater_android Consumer ProGuard/R8 Rules
# Automatically exported to consuming applications (apps/mobile) via
# consumerProguardFiles in build.gradle.kts.
# ==============================================================================

# 1. Pigeon generated bridge, host API implementation, and install receiver.
# Pigeon dispatches through generated BasicMessageChannel handlers and the
# system instantiates UpdateInstallReceiver by name; keep the whole package.
-keep class dev.brickvpn.updater.** { *; }
-keep interface dev.brickvpn.updater.** { *; }

# 2. Preserve attributes required by Pigeon codecs and Kotlin metadata.
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,Exceptions,SourceFile,LineNumberTable

# 3. Preserve enum static methods used by Pigeon codecs under R8 optimize mode.
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
