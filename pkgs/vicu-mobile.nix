# Vicu for Android (https://github.com/rendyhd/Vicu-Mobile), the Kotlin/Compose
# companion to the desktop Vicu app. Build the release APK from source with
# the Android SDK/NDK and a Gradle dependency MITM cache.
#
# The native speech engine (native/speech) builds whisper.cpp through CMake's
# FetchContent, so point VICU_WHISPER_SOURCE_DIR at the Nix-prefetched source
# instead of letting the build download it. Use `gradle.fetchDeps` (via the
# package's mitmCache.updateScript) to refresh android-deps.json after a
# version bump; do not run ./gradlew, which would try to download Gradle.
{
  androidenv,
  fetchFromGitHub,
  jdk17,
  lib,
  pkgs,
  stdenv,
}:

let
  pname = "vicu-mobile";
  version = "3.0.5";
  # Mirrors version.properties in the upstream tag.
  versionCode = 63;

  # Build with the exact Gradle version upstream's wrapper pins. Newer Gradle
  # releases change variant attribute matching in a way AGP 9.0.1/KMP rejects.
  gradlePackages = pkgs."gradle-packages";
  gradle = pkgs.callPackage gradlePackages.wrapGradle {
    "gradle-unwrapped" = gradlePackages.mkGradle {
      version = "9.1.0";
      hash = "sha256-oX3dhaJran9d23H/iwX8UQTAICxuZHgkKXkMkzaGyAY=";
      defaultJava = jdk17;
    };
  };

  # Upstream's Android Gradle Plugin 9 build pins platform 36, build-tools
  # 36.0.0, NDK 27.1.12297006 and CMake 3.22.1 in app/build.gradle.kts.
  android = androidenv.override { licenseAccepted = true; };
  androidPackages = android.composeAndroidPackages {
    platformVersions = [ "36" ];
    buildToolsVersions = [ "36.0.0" ];
    cmakeVersions = [ "3.22.1" ];
    includeNDK = true;
    ndkVersions = [ "27.1.12297006" ];
    includeEmulator = false;
    includeSystemImages = false;
    includeSources = false;
  };
  androidSdk = androidPackages.androidsdk;
  androidHome = "${androidSdk}/libexec/android-sdk";
  androidNdk = "${androidHome}/ndk/27.1.12297006";
  cmakeHome = "${androidHome}/cmake/3.22.1";

  # native/speech/CMakeLists.txt pins whisper.cpp v1.9.5 and its tarball hash.
  whisperSrc = fetchFromGitHub {
    owner = "ggml-org";
    repo = "whisper.cpp";
    tag = "v1.9.5";
    hash = "sha256-Qqqpt+pvCQwSbyaBr1bdb7q+3LbELTcloHdiSikGPc4=";
  };
in
stdenv.mkDerivation (finalAttrs: {
  inherit pname version;

  src = fetchFromGitHub {
    owner = "rendyhd";
    repo = "Vicu-Mobile";
    tag = "v${version}";
    hash = "sha256-LzwJMNlqJ/KCYD2nmPecqS3wA0ZBkjqqnbdwzuLWabQ=";
  };

  nativeBuildInputs = [
    gradle
    jdk17
  ];

  buildInputs = [
    androidSdk
  ];

  # Keep the native speech libraries and their symbols intact for the APK.
  dontStrip = true;

  # Upstream signs releases only when keystore.properties exists; fall back to
  # Android's debug key for a directly installable local sideload APK (not
  # signed with upstream's release key).
  postPatch = ''
    substituteInPlace app/build.gradle.kts \
      --replace-fail '"-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON",' \
        '"-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON", "-DVICU_WHISPER_SOURCE_DIR=${whisperSrc}",'

    # Upstream only signs releases when keystore.properties is present. Sign
    # this local sideload build with the Android debug key so the APK can be
    # installed directly; override keystore.properties to use a real key.
    substituteInPlace app/build.gradle.kts \
      --replace-fail '            if (keystorePropsFile.exists()) {
                    signingConfig = signingConfigs.getByName("release")
                }' \
        '            signingConfig = if (keystorePropsFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")'
  '';

  mitmCache = gradle.fetchDeps {
    pkg = finalAttrs.finalPackage;
    data = ./vicu-mobile/android-deps.json;
  };

  # Resolve dependencies through the real release task instead of the generic
  # init script, which eagerly resolves every configuration and trips AGP's
  # variant matching.
  gradleUpdateTask = ":app:assembleRelease";

  gradleFlags = [
    "--no-parallel"
    "--max-workers=2"
  ];

  configurePhase = ''
    runHook preConfigure

    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    export JAVA_HOME="${jdk17.home}"
    export JAVA_TOOL_OPTIONS="-Duser.home=$HOME"
    export ANDROID_HOME="${androidHome}"
    export ANDROID_SDK_ROOT="$ANDROID_HOME"
    export ANDROID_NDK_ROOT="${androidNdk}"
    export ANDROID_NDK_HOME="${androidNdk}"
    export ANDROID_USER_HOME="$HOME/.android"
    export PATH="${cmakeHome}/bin:$PATH"
    export CMAKE_BUILD_PARALLEL_LEVEL=2
    export GRADLE_OPTS="-Dorg.gradle.project.android.aapt2FromMavenOverride=$ANDROID_HOME/build-tools/36.0.0/aapt2 -Dorg.gradle.jvmargs=-Xmx3g -Dfile.encoding=UTF-8"

    cat > local.properties <<EOF
    sdk.dir=$ANDROID_HOME
    cmake.dir=${cmakeHome}
    EOF

    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    gradle :app:assembleRelease
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm0644 app/build/outputs/apk/release/app-release.apk \
      "$out/vicu-mobile-${version}.apk"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test -s "$out/vicu-mobile-${version}.apk"
    ${androidHome}/build-tools/36.0.0/aapt2 dump badging \
      "$out/vicu-mobile-${version}.apk" \
      | grep -F "versionCode='${toString versionCode}' versionName='${version}'"
    runHook postInstallCheck
  '';

  passthru.category = "Mobile Apps";

  meta = {
    description = "Vicu for Android, the Vikunja task manager built from upstream source";
    longDescription = ''
      Vicu is a keyboard-driven task manager for Vikunja. This package builds
      the Android app from the Kotlin/Compose Multiplatform source, including
      the bundled whisper.cpp speech engine.
    '';
    homepage = "https://github.com/rendyhd/Vicu-Mobile";
    changelog = "https://github.com/rendyhd/Vicu-Mobile/releases/tag/v${version}";
    downloadPage = "https://github.com/rendyhd/Vicu-Mobile/releases";
    license = lib.licenses.mit;
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryBytecode
      binaryNativeCode
    ];
    maintainers = [ ];
    platforms = [ "x86_64-linux" ];
  };
})
