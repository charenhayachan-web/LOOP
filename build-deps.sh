#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
PREFIX="$ROOT/Vendor/ios"
mkdir -p Vendor/src "$PREFIX"
git clone --depth 1 --branch v5.8.5 https://github.com/tukaani-project/xz.git Vendor/src/xz
git clone --depth 1 --branch v3.8.12 https://github.com/libarchive/libarchive.git Vendor/src/libarchive
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
COMMON=(-G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_FIND_ROOT_PATH="$PREFIX;$SDK" -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER)
cmake -S Vendor/src/xz -B Vendor/build-xz "${COMMON[@]}" -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DXZ_NLS=OFF -DXZ_TOOL_XZ=OFF -DXZ_TOOL_XZDEC=OFF -DXZ_TOOL_LZMADEC=OFF -DXZ_TOOL_LZMAINFO=OFF -DXZ_TOOL_SCRIPTS=OFF
cmake --build Vendor/build-xz --parallel 3
cmake --install Vendor/build-xz
cmake -S Vendor/src/libarchive -B Vendor/build-archive "${COMMON[@]}" -DBUILD_SHARED_LIBS=OFF  -DCMAKE_TRY_COMPILE_TARGET_TYPE=EXECUTABLE -DHAVE_FUTIMESAT=OFF -DENABLE_TAR=OFF -DENABLE_CPIO=OFF -DENABLE_CAT=OFF -DENABLE_UNZIP=OFF -DENABLE_INSTALL=ON -DENABLE_OPENSSL=OFF -DENABLE_MBEDTLS=OFF -DENABLE_NETTLE=OFF -DENABLE_LIBB2=OFF -DENABLE_LZ4=OFF -DENABLE_ZSTD=OFF -DENABLE_LZO=OFF -DENABLE_LIBXML2=OFF -DENABLE_EXPAT=OFF -DENABLE_PCREPOSIX=OFF -DENABLE_PCRE2POSIX=OFF -DENABLE_ACL=OFF -DENABLE_XATTR=OFF -DENABLE_LZMA=ON -DENABLE_ZLIB=ON -DLIBLZMA_LIBRARY="$PREFIX/lib/liblzma.a" -DLIBLZMA_INCLUDE_DIR="$PREFIX/include"
cmake --build Vendor/build-archive --target archive_static --parallel 3
mkdir -p "$PREFIX/lib" "$PREFIX/include"
cp Vendor/build-archive/libarchive/libarchive.a "$PREFIX/lib/"
cp Vendor/src/libarchive/libarchive/archive.h "$PREFIX/include/"
cp Vendor/src/libarchive/libarchive/archive_entry.h "$PREFIX/include/"
test -f "$PREFIX/lib/libarchive.a"
test -f "$PREFIX/lib/liblzma.a"
mkdir -p App/Resources
cp Vendor/src/libarchive/COPYING App/Resources/libarchive-LICENSE.txt
cp Vendor/src/xz/COPYING App/Resources/xz-LICENSE.txt
