FROM swift:6.4.4-jammy

ENV DEBIAN_FRONTEND=noninteractive RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo PATH=/opt/cargo/bin:$PATH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl gpg \
    && curl --proto =https --tlsv1.2 -sSf -o /tmp/llvm.key https://apt.llvm.org/llvm-snapshot.gpg.key \
    && echo "8b2a587ffd672c4687e7581dad4b2f6c1bb2ad6b480cd9771ba2ff48e0b8c75d  /tmp/llvm.key" | sha256sum -c \
    && gpg --dearmor -o /usr/share/keyrings/llvm.gpg /tmp/llvm.key && rm /tmp/llvm.key \
    && echo "deb [signed-by=/usr/share/keyrings/llvm.gpg] https://apt.llvm.org/jammy/ llvm-toolchain-jammy-18 main" > /etc/apt/sources.list.d/llvm.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends git python3 python3-pip clang-18 lld-18 llvm-18 ninja-build nasm gperf make perl pkg-config gcc \
        libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev \
        libx11-dev libxcomposite-dev libxdamage-dev libxext-dev libxfixes-dev libxrandr-dev libxtst-dev \
        libfontconfig-dev libfreetype-dev libxkbcommon-dev libxkbcommon-x11-dev libwebkit2gtk-4.1-dev \
    && printf '%s\n' \
        "cmake==3.28.3 --hash=sha256:35b14086257dc7ce8e83c19d2d20f7953d584fa3c9d1904211d8498fe1134ecc --hash=sha256:795c4c7f0ad16cc6553085502a76aa7fcf36fd2f4c8420542d1c7f3be6f9de1e --hash=sha256:d3bc42bf54ea3d64e5d81eb31275076817507cf4a6aa07a49ffc01985cae1f09" \
        "meson==1.3.2 --hash=sha256:0ba4a71fbc060c44721c7b674807598c5af9ea51335073cae7a3e9a95b375c89" > /tmp/tools.txt \
    && pip install --no-cache-dir --require-hashes -r /tmp/tools.txt && rm /tmp/tools.txt \
    && case "$(uname -m)" in \
        x86_64) rustup=20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c ;; \
        aarch64) rustup=e3853c5a252fca15252d07cb23a1bdd9377a8c6f3efa01531109281ae47f841c ;; \
        *) exit 1 ;; \
    esac \
    && curl --proto =https --tlsv1.2 -sSf -o /tmp/rustup-init "https://static.rust-lang.org/rustup/archive/1.28.2/$(uname -m)-unknown-linux-gnu/rustup-init" \
    && echo "$rustup  /tmp/rustup-init" | sha256sum -c && chmod +x /tmp/rustup-init \
    && /tmp/rustup-init -y --no-modify-path --profile minimal --default-toolchain 1.100.0 && rm /tmp/rustup-init \
    && chmod -R a+rwX /opt/cargo /opt/rustup
RUN apt-get install -y --no-install-recommends g++ libstdc++-12-dev \
    && case "$(dpkg --print-architecture)" in \
        arm64) noble_archive=https://ports.ubuntu.com/ubuntu-ports ;; \
        *) noble_archive=http://archive.ubuntu.com/ubuntu ;; \
    esac \
    && echo "deb $noble_archive noble main" > /etc/apt/sources.list.d/noble.list \
    && apt-get update \
    && cd /tmp && apt-get download libpipewire-0.3-dev/noble libspa-0.2-dev/noble \
    && for package in *.deb; do dpkg-deb -x "$package" headers; done \
    && cp -a headers/usr/include/. /usr/include/ \
    && rm -r headers *.deb /etc/apt/sources.list.d/noble.list
RUN sed -i -z 's|#ifdef __USE_GNU\n/\* Find the first occurrence of NEEDLE|#ifdef __USE_MISC\n/* Find the first occurrence of NEEDLE|' /usr/include/string.h \
    && grep -A1 '^#ifdef __USE_MISC' /usr/include/string.h | grep -q 'first occurrence of NEEDLE'
RUN git config --system --add safe.directory '*'
