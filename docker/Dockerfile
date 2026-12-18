# GNOME desktop over RDP in one Docker image (Ubuntu 24.04).
# GNOME Shell runs headless (Wayland); GNOME Remote Desktop serves RDP;
# frpc publishes it through the Azure relay. No systemd needed.
FROM ubuntu:24.04

ARG FRP_VERSION=0.72.0
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

# Skip docs and man pages: smaller image, faster build.
RUN printf '%s\n' 'path-exclude /usr/share/doc/*' 'path-exclude /usr/share/man/*' \
        'path-exclude /usr/share/info/*' > /etc/dpkg/dpkg.cfg.d/01-nodoc \
 && printf 'Acquire::Retries "5";\nAcquire::http::Timeout "20";\n' > /etc/apt/apt.conf.d/99-retries

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl gnupg software-properties-common gpg-agent \
 && add-apt-repository -y ppa:xtradeb/apps \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      gnome-session gnome-shell ubuntu-session gnome-settings-daemon \
      gnome-control-center gnome-terminal nautilus gnome-text-editor \
      eog file-roller gnome-tweaks gnome-system-monitor \
      gnome-shell-extension-ubuntu-dock gnome-shell-extension-appindicator \
      yaru-theme-gnome-shell yaru-theme-gtk yaru-theme-icon fonts-ubuntu \
      libgl1-mesa-dri xdg-desktop-portal-gnome xdg-user-dirs dconf-cli \
      dbus dbus-x11 at-spi2-core xwayland \
      gnome-remote-desktop pipewire pipewire-pulse wireplumber fuse3 openssl \
      chromium fonts-noto-color-emoji \
      sudo procps iproute2 wget unzip htop nano \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

# frp client: connects out to the Azure relay.
RUN curl -fsSL -o /tmp/frp.tgz \
      "https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/frp_${FRP_VERSION}_linux_amd64.tar.gz" \
 && tar -xzf /tmp/frp.tgz -C /tmp \
 && install -m 755 "/tmp/frp_${FRP_VERSION}_linux_amd64/frpc" /usr/local/bin/frpc \
 && rm -rf /tmp/frp*

# Desktop user with passwordless sudo (password is set at start from VNC_PASSWORD).
RUN useradd -m -s /bin/bash -G sudo rdpuser \
 && echo 'rdpuser ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/rdpuser \
 && chmod 440 /etc/sudoers.d/rdpuser

# Defaults: no lock screen, no blanking, dark Yaru theme, dock apps.
RUN mkdir -p /etc/dconf/profile /etc/dconf/db/local.d \
 && printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user \
 && printf '%s\n' \
      '[org/gnome/desktop/screensaver]' 'lock-enabled=false' 'idle-activation-enabled=false' '' \
      '[org/gnome/desktop/session]' 'idle-delay=uint32 0' '' \
      '[org/gnome/desktop/lockdown]' 'disable-lock-screen=true' 'disable-log-out=true' 'disable-user-switching=true' '' \
      '[org/gnome/desktop/interface]' "color-scheme='prefer-dark'" "gtk-theme='Yaru-dark'" "icon-theme='Yaru'" '' \
      '[org/gnome/shell]' "favorite-apps=['chromium.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Terminal.desktop', 'org.gnome.TextEditor.desktop', 'gnome-control-center.desktop']" \
      > /etc/dconf/db/local.d/00-rdp \
 && dconf update

# Chromium in a container: no user-namespace sandbox, no GPU. SwiftShader
# flags let WebGL sites (browser games) render on the CPU.
RUN mkdir -p /etc/chromium.d \
 && echo 'export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --no-sandbox --enable-unsafe-swiftshader --ignore-gpu-blocklist"' \
      > /etc/chromium.d/container

COPY start-desktop.sh /usr/local/bin/start-desktop
COPY gnome-rdp-session /usr/local/bin/gnome-rdp-session
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 755 /usr/local/bin/start-desktop /usr/local/bin/gnome-rdp-session /usr/local/bin/entrypoint.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
