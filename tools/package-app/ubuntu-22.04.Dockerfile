FROM swift:6.4.4-jammy

ENV DEBIAN_FRONTEND=noninteractive RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo PATH=/opt/cargo/bin:$PATH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl gpg \
    && curl --proto =https --tlsv1.2 -sSf https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/llvm.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/llvm.gpg] https://apt.llvm.org/jammy/ llvm-toolchain-jammy-18 main" > /etc/apt/sources.list.d/llvm.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends git python3 python3-pip clang-18 lld-18 llvm-18 ninja-build nasm gperf make perl pkg-config gcc \
        libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev \
        libx11-dev libxcomposite-dev libxdamage-dev libxext-dev libxfixes-dev libxrandr-dev libxtst-dev \
        libfontconfig-dev libfreetype-dev libxkbcommon-dev libxkbcommon-x11-dev \
    && pip install --no-cache-dir cmake==3.28.3 meson==1.3.2 \
    && curl --proto =https --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal \
    && chmod -R a+rwX /opt/cargo /opt/rustup
RUN apt-get install -y --no-install-recommends g++ libstdc++-12-dev \
    && echo "deb http://archive.ubuntu.com/ubuntu noble main" > /etc/apt/sources.list.d/noble.list \
    && apt-get update \
    && cd /tmp && apt-get download libpipewire-0.3-dev/noble libspa-0.2-dev/noble \
    && for package in *.deb; do dpkg-deb -x "$package" headers; done \
    && cp -a headers/usr/include/. /usr/include/ \
    && rm -r headers *.deb /etc/apt/sources.list.d/noble.list
RUN sed -i -z 's|#ifdef __USE_GNU\n/\* Find the first occurrence of NEEDLE|#ifdef __USE_MISC\n/* Find the first occurrence of NEEDLE|' /usr/include/string.h \
    && grep -A1 '^#ifdef __USE_MISC' /usr/include/string.h | grep -q 'first occurrence of NEEDLE'
RUN git config --system --add safe.directory '*'
