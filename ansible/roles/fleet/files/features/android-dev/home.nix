# Android SDK, JDK 17, and Gradle for local Android app builds.
# License acceptance lives in ../../flake.nix.
{pkgs, ...}: let
  androidComposition = pkgs.androidenv.composeAndroidPackages {
    platformVersions = ["35"];
    buildToolsVersions = ["35.0.0"];
    cmakeVersions = [];
    includeEmulator = false;
    includeSystemImages = false;
    includeNDK = false;
  };
  androidSdk = androidComposition.androidsdk;
  androidHome = "${androidSdk}/libexec/android-sdk";
in {
  home.packages = [
    # Exposes adb, fastboot, and sdkmanager in bin/.
    androidSdk
    pkgs.jdk17
    pkgs.gradle
  ];

  home.sessionVariables = {
    ANDROID_HOME = androidHome;
    ANDROID_SDK_ROOT = androidHome;
    JAVA_HOME = "${pkgs.jdk17.home}";
  };

  systemd.user.sessionVariables = {
    ANDROID_HOME = androidHome;
    ANDROID_SDK_ROOT = androidHome;
    JAVA_HOME = "${pkgs.jdk17.home}";
  };
}
