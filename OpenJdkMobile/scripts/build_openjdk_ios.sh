#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-all}" # host | sim-x86_64 | sim-arm64 | device | all
TOOLCHAIN_ROOT="${LEAFLOW_TOOLCHAIN_ROOT:-$HOME/.local/legado-toolchain}"
export PATH="$TOOLCHAIN_ROOT/tools/bin:$PATH"

JDK26_HOME="$TOOLCHAIN_ROOT/jdk26/Contents/Home"
MOBILE_SRC="$TOOLCHAIN_ROOT/src/openjdk-mobile"
LIBFFI_OUT="$TOOLCHAIN_ROOT/libffi-ios"
CUPS_INC="$(xcrun --sdk macosx --show-sdk-path)/usr/include"
NCPU="$(sysctl -n hw.ncpu)"
HOST_ARCH="$(uname -m)"

if [ ! -d "$MOBILE_SRC" ]; then
  echo "ERROR: $MOBILE_SRC not found. Run OpenJdkMobile/scripts/setup_toolchain.sh first." >&2
  exit 1
fi

patch_openjdk_ios_framework_lookup() {
  echo ">>> Ensuring OpenJDK Mobile iOS framework static symbol lookup patch is applied..."
  python3 - "$MOBILE_SRC" <<'PY'
import pathlib, sys

src_root = pathlib.Path(sys.argv[1])
marker = "LEAFLOW_IOS_FRAMEWORK_HANDLE"

os_posix = src_root / "src/hotspot/os/posix/os_posix.cpp"
os_text = os_posix.read_text(encoding="utf-8")
if marker not in os_text:
    old_os = """void* os::get_default_process_handle() {
#ifdef __APPLE__
  // MacOS X needs to use RTLD_FIRST instead of RTLD_LAZY
  // to avoid finding unexpected symbols on second (or later)
  // loads of a library.
  return (void*)::dlopen(nullptr, RTLD_FIRST);
#else
  return (void*)::dlopen(nullptr, RTLD_LAZY);
#endif
}"""
    new_os = """void* os::get_default_process_handle() {
#ifdef __APPLE__
  // LEAFLOW_IOS_FRAMEWORK_HANDLE: When JVM/JDK static libs are linked inside a dynamic
  // framework (e.g. LegadoCoreEngine.framework), dlopen(nullptr, RTLD_FIRST) only inspects
  // the host executable and returns NULL for static JDK/ZIP/JNI symbols inside the framework.
  if (is_vm_statically_linked()) {
    Dl_info dl_info;
    if (::dladdr((const void*)&os::get_default_process_handle, &dl_info) != 0 &&
        dl_info.dli_fname != nullptr) {
      void* self_handle = ::dlopen(dl_info.dli_fname, RTLD_LAZY | RTLD_NOLOAD | RTLD_FIRST);
      if (self_handle != nullptr) {
        return self_handle;
      }
    }
    return RTLD_DEFAULT;
  }
  // MacOS X needs to use RTLD_FIRST instead of RTLD_LAZY
  // to avoid finding unexpected symbols on second (or later)
  // loads of a library.
  return (void*)::dlopen(nullptr, RTLD_FIRST);
#else
  return (void*)::dlopen(nullptr, RTLD_LAZY);
#endif
}"""
    if old_os not in os_text:
        raise SystemExit(f"ERROR: Could not locate expected os::get_default_process_handle() in {os_posix}")
    os_posix.write_text(os_text.replace(old_os, new_os, 1), encoding="utf-8")
    print(f"Patched {os_posix}")
else:
    print(f"Already patched: {os_posix}")

jni_md = src_root / "src/java.base/unix/native/libjava/jni_util_md.c"
jni_text = jni_md.read_text(encoding="utf-8")
if marker not in jni_text:
    old_inc = '#include "dlfcn.h"\n'
    new_inc = '#include "dlfcn.h"\n#ifdef __APPLE__\n#include <TargetConditionals.h>\n#endif\n'
    if old_inc not in jni_text:
        raise SystemExit(f"ERROR: Could not locate dlfcn.h include in {jni_md}")
    jni_text = jni_text.replace(old_inc, new_inc, 1)

    old_fn = """#ifdef __APPLE__
    procHandle = (void*)dlopen(NULL, RTLD_FIRST);
#else
    procHandle = (void*)dlopen(NULL, RTLD_LAZY);
#endif"""
    new_fn = """#ifdef __APPLE__
#if defined(STATIC_BUILD) || TARGET_OS_IPHONE
    /* LEAFLOW_IOS_FRAMEWORK_HANDLE: resolve the image containing libjava (e.g. LegadoCoreEngine.framework). */
    Dl_info dl_info;
    if (dladdr((const void*)&getProcessHandle, &dl_info) != 0 &&
        dl_info.dli_fname != NULL) {
        procHandle = (void*)dlopen(dl_info.dli_fname, RTLD_LAZY | RTLD_NOLOAD | RTLD_FIRST);
        if (procHandle != NULL) {
            return procHandle;
        }
    }
    procHandle = RTLD_DEFAULT;
    return procHandle;
#else
    procHandle = (void*)dlopen(NULL, RTLD_FIRST);
#endif
#else
    procHandle = (void*)dlopen(NULL, RTLD_LAZY);
#endif"""
    if old_fn not in jni_text:
        raise SystemExit(f"ERROR: Could not locate expected getProcessHandle() in {jni_md}")
    jni_md.write_text(jni_text.replace(old_fn, new_fn, 1), encoding="utf-8")
    print(f"Patched {jni_md}")
else:
    print(f"Already patched: {jni_md}")

sig_marker = "LEAFLOW_IOS_ZERO_SIGNAL_FIX"

os_zero = src_root / "src/hotspot/os_cpu/bsd_zero/os_bsd_zero.cpp"
zero_text = os_zero.read_text(encoding="utf-8")
if sig_marker not in zero_text:
    old_zero_inc = '#include "utilities/vmError.hpp"\n'
    new_zero_inc = (
        '#include "utilities/vmError.hpp"\n'
        '#if defined(__APPLE__) && defined(__aarch64__)\n'
        '#include <mach/arm/thread_status.h>\n'
        '#endif\n'
    )
    if old_zero_inc not in zero_text:
        raise SystemExit(f"ERROR: Could not locate vmError.hpp include in {os_zero}")
    zero_text = zero_text.replace(old_zero_inc, new_zero_inc, 1)

    old_zero_pc = """address os::Posix::ucontext_get_pc(const ucontext_t* uc) {
  ShouldNotCallThis();
  return nullptr;
}

void os::Posix::ucontext_set_pc(ucontext_t * uc, address pc) {
  ShouldNotCallThis();
}"""
    new_zero_pc = """address os::Posix::ucontext_get_pc(const ucontext_t* uc) {
#if defined(__APPLE__) && defined(__aarch64__)
  // LEAFLOW_IOS_ZERO_SIGNAL_FIX: On iOS/macOS arm64 Zero VM, read real PC instead of aborting.
  if (uc == nullptr || uc->uc_mcontext == nullptr) {
    return nullptr;
  }
  return (address)arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
#else
  ShouldNotCallThis();
  return nullptr;
#endif
}

void os::Posix::ucontext_set_pc(ucontext_t * uc, address pc) {
#if defined(__APPLE__) && defined(__aarch64__)
  if (uc != nullptr && uc->uc_mcontext != nullptr) {
    arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, (void*)pc);
  }
#else
  ShouldNotCallThis();
#endif
}"""
    if old_zero_pc not in zero_text:
        raise SystemExit(f"ERROR: Could not locate ucontext_get_pc/ucontext_set_pc in {os_zero}")
    os_zero.write_text(zero_text.replace(old_zero_pc, new_zero_pc, 1), encoding="utf-8")
    print(f"Patched {os_zero}")
else:
    print(f"Already patched: {os_zero}")

signals_cpp = src_root / "src/hotspot/os/posix/signals_posix.cpp"
sig_text = signals_cpp.read_text(encoding="utf-8")
if sig_marker not in sig_text:
    old_sig_head = """  bool signal_was_handled = false;

  // Handle assertion poison page accesses."""
    new_sig_head = """  bool signal_was_handled = false;

  // LEAFLOW_IOS_ZERO_SIGNAL_FIX: Ignore SIGPIPE/SIGXFSZ before touching ucontext_get_pc.
  if (sig == SIGPIPE || sig == SIGXFSZ) {
    PosixSignals::chained_handler(sig, info, ucVoid);
    return 1;
  }

  // Handle assertion poison page accesses."""
    if old_sig_head not in sig_text:
        raise SystemExit(f"ERROR: Could not locate signal_was_handled block in {signals_cpp}")
    sig_text = sig_text.replace(old_sig_head, new_sig_head, 1)

    old_install = """  set_signal_handler(SIGSEGV);
  set_signal_handler(SIGPIPE);
  set_signal_handler(SIGBUS);
  set_signal_handler(SIGILL);
  set_signal_handler(SIGFPE);
  PPC64_ONLY(set_signal_handler(SIGTRAP);)
  set_signal_handler(SIGXFSZ);"""
    new_install = """  set_signal_handler(SIGSEGV);
#if !(defined(__APPLE__) && defined(ZERO))
  set_signal_handler(SIGPIPE);
#endif
  set_signal_handler(SIGBUS);
  set_signal_handler(SIGILL);
  set_signal_handler(SIGFPE);
  PPC64_ONLY(set_signal_handler(SIGTRAP);)
#if !(defined(__APPLE__) && defined(ZERO))
  set_signal_handler(SIGXFSZ);
#endif"""
    if old_install not in sig_text:
        raise SystemExit(f"ERROR: Could not locate install_signal_handlers() calls in {signals_cpp}")
    sig_text = sig_text.replace(old_install, new_install, 1)
    signals_cpp.write_text(sig_text, encoding="utf-8")
    print(f"Patched {signals_cpp}")
else:
    print(f"Already patched: {signals_cpp}")
PY
}

patch_openjdk_ios_framework_lookup

build_host_jdk() {
  local conf_name
  if [ "$HOST_ARCH" = "arm64" ]; then
    conf_name="macosx-aarch64-server-release"
  else
    conf_name="macosx-x86_64-server-release"
  fi

  if [ -x "$MOBILE_SRC/build/$conf_name/jdk/bin/jmod" ] && [ -x "$MOBILE_SRC/build/$conf_name/jdk/bin/jlink" ]; then
    echo ">>> Host JDK already built: $MOBILE_SRC/build/$conf_name/jdk"
    return 0
  fi

  echo "============================================================"
  echo ">>> Configuring & Building Host JDK ($conf_name)"
  echo "============================================================"
  if ! xcrun metal --version >/dev/null 2>&1; then
    echo ">>> Metal toolchain not runnable; downloading MetalToolchain component..."
    xcodebuild -downloadComponent MetalToolchain
    xcrun metal --version || true
  fi
  (
    cd "$MOBILE_SRC"
    if [ ! -f "build/$conf_name/spec.gmk" ]; then
      bash configure \
        --with-conf-name="$conf_name" \
        --with-boot-jdk="$JDK26_HOME" \
        --with-jobs="$NCPU" \
        --with-cups-include="$CUPS_INC" \
        --disable-warnings-as-errors
    fi
    make CONF="$conf_name" JOBS="$NCPU" jdk-image
  )
  echo ">>> Host JDK ready: $MOBILE_SRC/build/$conf_name/jdk/bin/jlink"
}

build_slice() {
  local conf_name="$1"
  local target_triple="$2"
  local sdk_name="$3"
  local ffi_dir="$4"
  local extra_flags="$5"
  local cpp_arch="$6"

  local sdk_path
  sdk_path="$(xcrun --sdk "$sdk_name" --show-sdk-path)"

  echo "============================================================"
  echo ">>> Configuring OpenJDK Mobile: $conf_name ($target_triple)"
  echo "============================================================"
  (
    cd "$MOBILE_SRC"
    if [ ! -f "build/$conf_name/spec.gmk" ]; then
      local -a cfg_args=(
        --with-conf-name="$conf_name"
        --with-boot-jdk="$JDK26_HOME"
        --with-jobs="$NCPU"
        --disable-warnings-as-errors
        --enable-headless-only
        --openjdk-target="$target_triple"
        --with-jvm-variants=zero
        --with-sysroot="$sdk_path"
        --with-libffi-include="$ffi_dir/include"
        --with-libffi-lib="$ffi_dir"
        --with-cups-include="$CUPS_INC"
      )
      if [ -n "$extra_flags" ]; then
        cfg_args+=(
          --with-extra-cflags="$extra_flags"
          --with-extra-cxxflags="$extra_flags"
          --with-extra-ldflags="$extra_flags"
        )
      fi
      if [ -n "$cpp_arch" ]; then
        CPP="/usr/bin/clang -arch $cpp_arch -E" CXXCPP="/usr/bin/clang++ -arch $cpp_arch -E" \
          bash configure "${cfg_args[@]}"
      else
        bash configure "${cfg_args[@]}"
      fi
    else
      echo ">>> Reusing existing configure: build/$conf_name/spec.gmk"
    fi

    echo ">>> Building static-libs-image for $conf_name..."
    make CONF="$conf_name" JOBS="$NCPU" static-libs-image
  )

  echo ">>> Static libs produced for $conf_name:"
  ls -lh "$MOBILE_SRC/build/$conf_name/images/static-libs/lib/"*.a "$MOBILE_SRC/build/$conf_name/images/static-libs/lib/zero/libjvm.a"
}

case "$MODE" in
  host)
    build_host_jdk
    ;;
  sim-x86_64)
    build_slice \
      "iossim-x86_64-zero-release" \
      "x86_64-macos-ios" \
      "iphonesimulator" \
      "$LIBFFI_OUT/simulator-x86_64" \
      "-target x86_64-apple-ios16.0-simulator -mios-simulator-version-min=16.0" \
      "x86_64"
    ;;
  sim-arm64)
    build_slice \
      "iossim-arm64-zero-release" \
      "aarch64-macos-ios" \
      "iphonesimulator" \
      "$LIBFFI_OUT/simulator-arm64" \
      "-target arm64-apple-ios16.0-simulator -mios-simulator-version-min=16.0" \
      "arm64"
    ;;
  device)
    build_slice \
      "ios-aarch64-zero-release" \
      "aarch64-macos-ios" \
      "iphoneos" \
      "$LIBFFI_OUT/device" \
      "-target arm64-apple-ios16.0 -mios-version-min=16.0" \
      "arm64"
    ;;
  all)
    build_host_jdk
    if [ "${LEAFLOW_SIM_ARCH:-$HOST_ARCH}" = "arm64" ]; then
      "$0" sim-arm64
    else
      "$0" sim-x86_64
    fi
    "$0" device
    ;;
  *)
    echo "Usage: $0 [host|sim-x86_64|sim-arm64|device|all]" >&2
    exit 1
    ;;
esac
