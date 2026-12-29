#!/usr/bin/env bash
set -euo pipefail

TOOLCHAIN_ROOT="${LEAFLOW_TOOLCHAIN_ROOT:-$HOME/.local/legado-toolchain}"
DL_DIR="$TOOLCHAIN_ROOT/downloads"
TOOLS_PREFIX="$TOOLCHAIN_ROOT/tools"
SRC_DIR="$TOOLCHAIN_ROOT/src"
HOST_ARCH="$(uname -m)" # arm64 or x86_64
mkdir -p "$DL_DIR" "$TOOLS_PREFIX/bin" "$SRC_DIR"
export PATH="$TOOLS_PREFIX/bin:$PATH"

fetch_with_fallback() {
  local out="$1"
  shift
  if [ -f "$out" ]; then
    return 0
  fi
  local url
  for url in "$@"; do
    echo ">>> Downloading $(basename "$out") from $url ..."
    if curl --retry 4 --retry-delay 2 --connect-timeout 20 -fL "$url" -o "$out.tmp"; then
      mv "$out.tmp" "$out"
      return 0
    fi
    rm -f "$out.tmp"
    echo ">>> Warning: failed from $url, trying next mirror if available..." >&2
  done
  echo "ERROR: All download URLs failed for $(basename "$out")" >&2
  exit 1
}

link_jdk_home() {
  local src_home="$1"
  local dest_dir="$2"
  rm -rf "$dest_dir"
  mkdir -p "$dest_dir/Contents"
  ln -s "$src_home" "$dest_dir/Contents/Home"
}

# 0. JDK 21 (for Gradle 8.13 & Kotlin/JVM 21 compilation)
JDK21_DIR="$TOOLCHAIN_ROOT/jdk21"
if [ ! -x "$JDK21_DIR/Contents/Home/bin/java" ]; then
  if [ -n "${JAVA_HOME_21:-}" ] && [ -x "$JAVA_HOME_21/bin/java" ]; then
    link_jdk_home "$JAVA_HOME_21" "$JDK21_DIR"
  else
    if [ "$HOST_ARCH" = "arm64" ]; then
      ADOPTIUM_ARCH="aarch64"
    else
      ADOPTIUM_ARCH="x64"
    fi
    JDK21_TGZ="$DL_DIR/temurin-21_macos-${ADOPTIUM_ARCH}.tar.gz"
    fetch_with_fallback "$JDK21_TGZ" \
      "https://api.adoptium.net/v3/binary/latest/21/ga/mac/${ADOPTIUM_ARCH}/jdk/hotspot/normal/eclipse"
    rm -rf "$JDK21_DIR" "$DL_DIR/jdk21-extract"
    mkdir -p "$DL_DIR/jdk21-extract"
    tar xzf "$JDK21_TGZ" -C "$DL_DIR/jdk21-extract"
    mv "$DL_DIR/jdk21-extract"/jdk-* "$JDK21_DIR"
    rmdir "$DL_DIR/jdk21-extract"
  fi
fi
echo ">>> JDK 21: $("$JDK21_DIR/Contents/Home/bin/java" -version 2>&1 | head -n 1)"

# 1. Boot JDK 26+ (required by openjdk/mobile HEAD configure)
JDK26_DIR="$TOOLCHAIN_ROOT/jdk26"
if [ ! -x "$JDK26_DIR/Contents/Home/bin/java" ]; then
  if [ -n "${BOOT_JDK_HOME:-}" ] && [ -x "$BOOT_JDK_HOME/bin/java" ]; then
    link_jdk_home "$BOOT_JDK_HOME" "$JDK26_DIR"
  else
    if [ "$HOST_ARCH" = "arm64" ]; then
      JDK_SUFFIX="macos-aarch64"
      ADOPTIUM_ARCH="aarch64"
    else
      JDK_SUFFIX="macos-x64"
      ADOPTIUM_ARCH="x64"
    fi
    JDK26_TGZ="$DL_DIR/openjdk-26_${JDK_SUFFIX}_bin.tar.gz"
    if [ -n "${CI:-}" ]; then
      fetch_with_fallback "$JDK26_TGZ" \
        "https://api.adoptium.net/v3/binary/latest/26/ga/mac/${ADOPTIUM_ARCH}/jdk/hotspot/normal/eclipse" \
        "https://download.java.net/java/GA/jdk26.0.2/b0c9f158852441958268f05248d88856/9/GPL/openjdk-26.0.2_${JDK_SUFFIX}_bin.tar.gz" \
        "https://mirrors.huaweicloud.com/openjdk/26.0.2/openjdk-26.0.2_${JDK_SUFFIX}_bin.tar.gz"
    else
      fetch_with_fallback "$JDK26_TGZ" \
        "https://mirrors.huaweicloud.com/openjdk/26.0.2/openjdk-26.0.2_${JDK_SUFFIX}_bin.tar.gz" \
        "https://api.adoptium.net/v3/binary/latest/26/ga/mac/${ADOPTIUM_ARCH}/jdk/hotspot/normal/eclipse"
    fi
    rm -rf "$JDK26_DIR" "$DL_DIR/jdk26-extract"
    mkdir -p "$DL_DIR/jdk26-extract"
    tar xzf "$JDK26_TGZ" -C "$DL_DIR/jdk26-extract"
    mv "$DL_DIR/jdk26-extract"/jdk-* "$JDK26_DIR"
    rmdir "$DL_DIR/jdk26-extract"
  fi
fi
echo ">>> Boot JDK: $("$JDK26_DIR/Contents/Home/bin/java" -version 2>&1 | head -n 1)"

# 2. GNU M4 1.4.19
if [ ! -x "$TOOLS_PREFIX/bin/m4" ]; then
  if command -v gm4 >/dev/null 2>&1; then
    ln -sf "$(command -v gm4)" "$TOOLS_PREFIX/bin/m4"
  else
    M4_TGZ="$DL_DIR/m4-1.4.19.tar.gz"
    fetch_with_fallback "$M4_TGZ" \
      "https://ftpmirror.gnu.org/m4/m4-1.4.19.tar.gz" \
      "https://mirrors.aliyun.com/gnu/m4/m4-1.4.19.tar.gz"
    rm -rf "$SRC_DIR/m4-1.4.19"
    tar xzf "$M4_TGZ" -C "$SRC_DIR"
    (cd "$SRC_DIR/m4-1.4.19" && ./configure --prefix="$TOOLS_PREFIX" --quiet && make -j"$(sysctl -n hw.ncpu)" >/dev/null && make install >/dev/null)
  fi
fi
echo ">>> M4: $("$TOOLS_PREFIX/bin/m4" --version | head -n 1)"

# 3. GNU Autoconf 2.72
if [ ! -x "$TOOLS_PREFIX/bin/autoconf" ]; then
  if command -v autoconf >/dev/null 2>&1; then
    ln -sf "$(command -v autoconf)" "$TOOLS_PREFIX/bin/autoconf"
    command -v autoheader >/dev/null 2>&1 && ln -sf "$(command -v autoheader)" "$TOOLS_PREFIX/bin/autoheader" || true
    command -v autom4te >/dev/null 2>&1 && ln -sf "$(command -v autom4te)" "$TOOLS_PREFIX/bin/autom4te" || true
  else
    AC_TGZ="$DL_DIR/autoconf-2.72.tar.gz"
    fetch_with_fallback "$AC_TGZ" \
      "https://ftpmirror.gnu.org/autoconf/autoconf-2.72.tar.gz" \
      "https://mirrors.aliyun.com/gnu/autoconf/autoconf-2.72.tar.gz"
    rm -rf "$SRC_DIR/autoconf-2.72"
    tar xzf "$AC_TGZ" -C "$SRC_DIR"
    (cd "$SRC_DIR/autoconf-2.72" && M4="$TOOLS_PREFIX/bin/m4" ./configure --prefix="$TOOLS_PREFIX" --quiet && make -j"$(sysctl -n hw.ncpu)" >/dev/null && make install >/dev/null)
  fi
fi
echo ">>> Autoconf: $("$TOOLS_PREFIX/bin/autoconf" --version | head -n 1)"

# 4. GNU Make >= 4.0
if [ ! -x "$TOOLS_PREFIX/bin/make" ]; then
  if command -v gmake >/dev/null 2>&1; then
    ln -sf "$(command -v gmake)" "$TOOLS_PREFIX/bin/make"
  else
    MAKE_TGZ="$DL_DIR/make-4.4.1.tar.gz"
    fetch_with_fallback "$MAKE_TGZ" \
      "https://ftpmirror.gnu.org/make/make-4.4.1.tar.gz" \
      "https://mirrors.aliyun.com/gnu/make/make-4.4.1.tar.gz"
    rm -rf "$SRC_DIR/make-4.4.1"
    tar xzf "$MAKE_TGZ" -C "$SRC_DIR"
    (cd "$SRC_DIR/make-4.4.1" && ./configure --prefix="$TOOLS_PREFIX" --quiet && make -j"$(sysctl -n hw.ncpu)" >/dev/null && make install >/dev/null)
  fi
fi
echo ">>> GNU Make: $("$TOOLS_PREFIX/bin/make" --version | head -n 1)"

# 5. Gradle 8.13
GRADLE_DIR="$TOOLCHAIN_ROOT/gradle"
if [ ! -x "$GRADLE_DIR/bin/gradle" ]; then
  GRADLE_ZIP="$DL_DIR/gradle-8.13-bin.zip"
  if [ -n "${CI:-}" ]; then
    fetch_with_fallback "$GRADLE_ZIP" \
      "https://services.gradle.org/distributions/gradle-8.13-bin.zip" \
      "https://mirrors.cloud.tencent.com/gradle/gradle-8.13-bin.zip"
  else
    fetch_with_fallback "$GRADLE_ZIP" \
      "https://mirrors.cloud.tencent.com/gradle/gradle-8.13-bin.zip" \
      "https://services.gradle.org/distributions/gradle-8.13-bin.zip"
  fi
  rm -rf "$GRADLE_DIR" "$DL_DIR/gradle-extract"
  mkdir -p "$DL_DIR/gradle-extract"
  unzip -q "$GRADLE_ZIP" -d "$DL_DIR/gradle-extract"
  mv "$DL_DIR/gradle-extract"/gradle-* "$GRADLE_DIR"
  rmdir "$DL_DIR/gradle-extract"
fi
echo ">>> Gradle: $(JAVA_HOME="$JDK21_DIR/Contents/Home" "$GRADLE_DIR/bin/gradle" --version | grep '^Gradle ')"

# 6. libffi 3.5.2 (clean autotools cross-build for iOS device arm64 + simulator x86_64/arm64)
LIBFFI_OUT="$TOOLCHAIN_ROOT/libffi-ios"
if [ ! -f "$LIBFFI_OUT/device/libffi.a" ] || [ ! -f "$LIBFFI_OUT/simulator-x86_64/libffi.a" ] || [ ! -f "$LIBFFI_OUT/simulator-arm64/libffi.a" ]; then
  FFI_TGZ="$DL_DIR/libffi-3.5.2.tar.gz"
  fetch_with_fallback "$FFI_TGZ" \
    "https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz"
  rm -rf "$SRC_DIR/libffi-3.5.2"
  tar xzf "$FFI_TGZ" -C "$SRC_DIR"

  build_libffi_slice() {
    local name="$1"
    local host_triple="$2"
    local sdk="$3"
    local arch="$4"
    local minflag="$5"
    local sdk_path
    sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
    local bdir="$SRC_DIR/libffi-3.5.2/build-$name"
    local prefix="$LIBFFI_OUT/$name"
    rm -rf "$bdir" "$prefix"
    mkdir -p "$bdir" "$prefix/include"
    local cc
    cc="$(xcrun --sdk "$sdk" --find clang)"
    local cflags="-arch $arch -isysroot $sdk_path $minflag -O2"
    echo ">>> Building libffi 3.5.2 ($name)..."
    (
      cd "$bdir"
      CC="$cc" CXX="$cc++" CFLAGS="$cflags" CXXFLAGS="$cflags" LDFLAGS="$cflags" \
        ../configure --host="$host_triple" --prefix="$prefix/stage" \
        --enable-static --disable-shared --disable-docs --quiet
      make -j"$(sysctl -n hw.ncpu)" >/dev/null
      make install >/dev/null
    )
    cp "$prefix/stage/lib/libffi.a" "$prefix/libffi.a"
    cp "$prefix/stage/include/"*.h "$prefix/include/"
    rm -rf "$prefix/stage"
  }

  build_libffi_slice "device" "aarch64-apple-darwin" "iphoneos" "arm64" "-mios-version-min=16.0"
  build_libffi_slice "simulator-x86_64" "x86_64-apple-darwin" "iphonesimulator" "x86_64" "-mios-simulator-version-min=16.0"
  build_libffi_slice "simulator-arm64" "aarch64-apple-darwin" "iphonesimulator" "arm64" "-mios-simulator-version-min=16.0"
fi
echo ">>> libffi device:     $(lipo -info "$LIBFFI_OUT/device/libffi.a")"
echo ">>> libffi sim-x86_64: $(lipo -info "$LIBFFI_OUT/simulator-x86_64/libffi.a")"
echo ">>> libffi sim-arm64:  $(lipo -info "$LIBFFI_OUT/simulator-arm64/libffi.a")"

# 7. Shallow clone openjdk/mobile
MOBILE_SRC="$SRC_DIR/openjdk-mobile"
if [ ! -d "$MOBILE_SRC/.git" ]; then
  echo ">>> Shallow cloning openjdk/mobile..."
  git clone --depth 1 https://github.com/openjdk/mobile.git "$MOBILE_SRC"
fi
echo ">>> openjdk/mobile HEAD: $(git -C "$MOBILE_SRC" log -1 --oneline)"
echo ">>> ALL TOOLCHAIN PREREQUISITES READY!"
