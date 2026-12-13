#!/bin/sh
# For CI on macOS: give Homebrew's httpd the layout of Debian's apache2, so
# that tests/rexxhttp-suite.sh (and RexxHTTP's runner, which it calls) runs
# there unchanged. Only what they use:
#
#   - Apache on port 80, started as root (it then runs as _www);
#   - /var/www/html as the document root, /var/log/apache2/error.log;
#   - /etc/apache2/{mods,conf}-{available,enabled}, included by httpd.conf;
#   - a2enmod, a2dismod, a2enconf and a2disconf, in /usr/local/bin. a2enmod
#     writes NAME.load for a module of Homebrew's httpd if there is none.
#
# Not for a machine of one's own: it rewrites Homebrew's httpd.conf (a copy
# is kept as httpd.conf.before-debian-layout). Run as root.
#
#   sudo tests/macos-debian-layout.sh
#
# Copyright 2026 Josep Maria Blasco -- Apache License 2.0

set -e
APXS=${APXS:-apxs}
CONF=$($APXS -q SYSCONFDIR)/httpd.conf
LIBEXEC=$($APXS -q LIBEXECDIR)

mkdir -p /etc/apache2/mods-available /etc/apache2/mods-enabled \
         /etc/apache2/conf-available /etc/apache2/conf-enabled \
         /var/www/html /var/log/apache2

[ -f "$CONF.before-debian-layout" ] || cp "$CONF" "$CONF.before-debian-layout"
cp "$CONF.before-debian-layout" "$CONF"
# One Listen, on 80; the rest is appended, and the last DocumentRoot and
# ErrorLog are the ones that count.
sed -i '' 's/^Listen .*/Listen 80/' "$CONF"
cat >> "$CONF" <<'EOF'

# Debian's layout, for mod_orx's CI (tests/macos-debian-layout.sh).
DocumentRoot "/var/www/html"
<Directory "/var/www/html">
    Options FollowSymLinks
    AllowOverride None
    Require all granted
</Directory>
ErrorLog "/var/log/apache2/error.log"
IncludeOptional /etc/apache2/mods-enabled/*.load
IncludeOptional /etc/apache2/mods-enabled/*.conf
IncludeOptional /etc/apache2/conf-enabled/*.conf
EOF

# The four commands: one script, by the name it is called with.
cat > /usr/local/bin/a2enmod <<EOF
#!/bin/sh
# Debian's a2enmod & co., for Homebrew's httpd (tests/macos-debian-layout.sh).
LIBEXEC="$LIBEXEC"
EOF
cat >> /usr/local/bin/a2enmod <<'EOF'
cmd=$(basename "$0")
for name; do
    case $name in -*) continue ;; esac
    case $cmd in
    a2enmod)
        load=/etc/apache2/mods-available/$name.load
        if [ ! -f "$load" ]; then
            [ -f "$LIBEXEC/mod_$name.so" ] || { echo "$cmd: no module $name" >&2; exit 1; }
            echo "LoadModule ${name}_module $LIBEXEC/mod_$name.so" > "$load"
        fi
        ln -sf "$load" /etc/apache2/mods-enabled/
        [ ! -f "/etc/apache2/mods-available/$name.conf" ] ||
            ln -sf "/etc/apache2/mods-available/$name.conf" /etc/apache2/mods-enabled/ ;;
    a2dismod)
        rm -f "/etc/apache2/mods-enabled/$name.load" "/etc/apache2/mods-enabled/$name.conf" ;;
    a2enconf)
        [ -f "/etc/apache2/conf-available/$name.conf" ] || { echo "$cmd: no conf $name" >&2; exit 1; }
        ln -sf "/etc/apache2/conf-available/$name.conf" /etc/apache2/conf-enabled/ ;;
    a2disconf)
        rm -f "/etc/apache2/conf-enabled/$name.conf" ;;
    esac
done
EOF
chmod 755 /usr/local/bin/a2enmod
for c in a2dismod a2enconf a2disconf; do ln -sf a2enmod "/usr/local/bin/$c"; done

"$($APXS -q SBINDIR)/httpd" -t
