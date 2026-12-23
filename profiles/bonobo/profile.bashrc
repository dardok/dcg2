#!/usr/bin/env bash

case ${CATEGORY}/${PN} in
    sci-ml/torchvision|sci-ml/torchaudio|sci-misc/causal-conv1d)
        CC=gcc-14
        CXX=g++-14
        CPP=cpp-14
        if declare -F filter-flags >/dev/null; then
            filter-flags -flto*
        else
            CFLAGS="${CFLAGS} -fno-lto"
            CXXFLAGS="${CXXFLAGS} -fno-lto"
            LDFLAGS="${LDFLAGS} -fno-lto"
        fi
        ;;
    sys-apps/busybox)
        # see https://bugs.gentoo.org/454294#c7
        ;;
    *)
        export KBUILD_OUTPUT="/usr/src/linux-obj"
        ;;
esac
