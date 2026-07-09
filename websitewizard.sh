#!/usr/bin/env bash
set -euo pipefail

# ==========================================================
#                      HELLO NERDS! 
#    this is an Interactive WordPress Client Site Creator
#                        MUST HAVE:  
#          Ubuntu Server + Apache + MariaDB + Certbot
#                
# How to use?:
#    chmod +x websitewizard.sh
#    sudo ./websitewizard.sh
# 
#  
# What it does:
#   - Asks for each input
#   - Shows what you typed
#   - Lets you confirm, retry, or quit
#   - Creates a WordPress site
#   - Creates a MariaDB database and user
#   - Creates an Apache VirtualHost
#   - Restricts /wp-admin to trusted IPs
#   - Optionally runs Certbot for HTTPS
#
#      !SYNTAX MIGHT CHANGE IN THE FUTURE, BEWARE!
# ==========================================================

#GIVE ME THE SUDOS
if [[ $EUID -ne 0 ]]; then
  echo "ERROR: Run this script with sudo."
  echo "Example: sudo ./websitewizard.sh"
  exit 1
fi

APACHE_USER="www-data"
APACHE_GROUP="www-data"
WP_URL="https://wordpress.org/latest.tar.gz"

# ---------- I gave functions to help ----------
confirm_value() {
  local label="$1"
  local value="$2"
  local answer

  while true; do
    echo "" >&2
    echo "$label: $value" >&2
    read -rp "Confirm this? [y]es / [r]etry / [q]uit: " answer
    answer="${answer,,}"

    case "$answer" in
      y|yes) return 0 ;;
      r|retry) return 1 ;;
      q|quit) echo "Cancelled." >&2; exit 0 ;;
      *) echo "Please type y, r, or q." >&2 ;;
    esac
  done
}

ask_confirmed() {
  local label="$1"
  local default_value="${2:-}"
  local validator="${3:-}"
  local value

  while true; do
    if [[ -n "$default_value" ]]; then
      read -rp "$label [$default_value]: " value
      value="${value:-$default_value}"
    else
      read -rp "$label: " value
    fi

    value="$(echo "$value" | xargs)"

    if [[ -z "$value" ]]; then
      echo "This cannot be empty." >&2
      continue
    fi

    if [[ -n "$validator" ]]; then
      if ! "$validator" "$value"; then
        continue
      fi
    fi

    if confirm_value "$label" "$value"; then
      printf '%s' "$value"
      return 0
    fi
  done
}

ask_yes_no_confirmed() {
  local label="$1"
  local default_value="${2:-y}"
  local value normalized

  while true; do
    read -rp "$label [y/n, default: $default_value]: " value
    value="${value:-$default_value}"
    normalized="${value,,}"

    case "$normalized" in
      y|yes) value="yes" ;;
      n|no) value="no" ;;
      *) echo "Please type y or n." >&2; continue ;;
    esac

    if confirm_value "$label" "$value"; then
      printf '%s' "$value"
      return 0
    fi
  done
}

valid_domain() {
  local domain="$1"
  if [[ ! "$domain" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z]{2,})+$ ]]; then
    echo "Invalid domain format. Example: joesplumbing.com" >&2
    return 1
  fi
  return 0
}

valid_email_or_skip() {
  local email="$1"
  if [[ "$email" == "skip" ]]; then
    return 0
  fi
  if [[ ! "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; then
    echo "Invalid email. Enter an email like owner@example.com, or type skip." >&2
    return 1
  fi
  return 0
}

valid_ip_list() {
  local ips="$1"
  local ip
  IFS=',' read -ra arr <<< "$ips"
  for ip in "${arr[@]}"; do
    ip="$(echo "$ip" | xargs)"
    if [[ ! "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      echo "Invalid IP: $ip" >&2
      echo "Use comma-separated IPs like: 192.168.1.120,192.168.30.10" >&2
      return 1
    fi
  done
  return 0
}

check_command() {
  command -v "$1" >/dev/null || { echo "ERROR: $1 is not installed."; exit 1; }
}

# ---------- intro ----------
echo "=========================================="
echo " IMA WORDPRESS WIZARD! AHAHAHA!"
echo "=========================================="
echo "(Every input will be shown back to you so you can confirm, retry, or quit.)"
echo ""

check_command apache2
check_command mariadb
check_command curl
check_command tar
check_command openssl
check_command python3

# ---------- collect inputs ----------
DOMAIN=$(ask_confirmed "Domain" "" valid_domain)
DOMAIN="${DOMAIN,,}"
echo ""
BUSINESS_NAME=$(ask_confirmed "Business name" "$DOMAIN")
echo ""
ADMIN_EMAIL=$(ask_confirmed "Admin/owner email, or type skip" "skip" valid_email_or_skip)
echo ""
ADMIN_IPS_RAW=$(ask_confirmed "Allowed /wp-admin IPs, comma-separated" "192.168.1.120" valid_ip_list)
echo ""
INSTALL_SSL=$(ask_yes_no_confirmed "Run Certbot SSL now? DNS must already point to this server" "y")
echo ""
FORCE_WWW=$(ask_yes_no_confirmed "Include www.$DOMAIN as an alias?" "y")
echo ""

WEB_ROOT="/var/www/$DOMAIN"
APACHE_CONF="/etc/apache2/sites-available/$DOMAIN.conf"
DB_SAFE_NAME=$(echo "$DOMAIN" | sed 's/[^a-zA-Z0-9]/_/g')
DB_NAME="${DB_SAFE_NAME}_wp"
DB_USER="${DB_SAFE_NAME}_user"
DB_PASS=$(openssl rand -base64 32 | tr -d '/+=' | cut -c1-24)
TMP_DIR="/tmp/wp-$DOMAIN"

IFS=',' read -ra ALLOWED_ADMIN_IPS <<< "$ADMIN_IPS_RAW"
for i in "${!ALLOWED_ADMIN_IPS[@]}"; do
  ALLOWED_ADMIN_IPS[$i]="$(echo "${ALLOWED_ADMIN_IPS[$i]}" | xargs)"
done

WWW_ALIAS=""
if [[ "$FORCE_WWW" == "yes" ]]; then
  WWW_ALIAS="www.$DOMAIN"
fi

# ---------- final review ----------
echo "=========================================="
echo " THE LAST TIME ILL CHECK BEFORE I MAKE IT"
echo "=========================================="
echo "Domain:              $DOMAIN"
echo "Business name:       $BUSINESS_NAME"
echo "Admin email:         $ADMIN_EMAIL"
echo "Web root:            $WEB_ROOT"
echo "Apache config:       $APACHE_CONF"
echo "Database name:       $DB_NAME"
echo "Database user:       $DB_USER"
echo "Allowed wp-admin IPs:${ALLOWED_ADMIN_IPS[*]}"
echo "Run SSL now:         $INSTALL_SSL"
echo "Include www alias:   $FORCE_WWW"
echo ""
FINAL_CONFIRM=$(ask_yes_no_confirmed "Create this website now?" "n")
if [[ "$FINAL_CONFIRM" != "yes" ]]; then
  echo "Cancelled. Nothing was changed."
  exit 0
fi

# ---------- preflight ----------
if [[ -d "$WEB_ROOT" ]]; then
  echo "ERROR: $WEB_ROOT already exists."
  exit 1
fi

if [[ -f "$APACHE_CONF" ]]; then
  echo "ERROR: Apache config already exists: $APACHE_CONF"
  exit 1
fi

if mariadb -N -B -e "SHOW DATABASES LIKE '$DB_NAME';" | grep -q "$DB_NAME"; then
  echo "ERROR: Database already exists: $DB_NAME"
  exit 1
fi

# ---------- create site ----------
echo "[1/8] Creating web folder..."
mkdir -p "$WEB_ROOT"

echo "[2/8] Downloading WordPress..."
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"
curl -fsSL "$WP_URL" -o "$TMP_DIR/latest.tar.gz"
tar -xzf "$TMP_DIR/latest.tar.gz" -C "$TMP_DIR"
cp -a "$TMP_DIR/wordpress/." "$WEB_ROOT/"
rm -rf "$TMP_DIR"

echo "[3/8] Creating MariaDB database and user..."
mariadb <<SQL
CREATE DATABASE \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';
FLUSH PRIVILEGES;
SQL

echo "[4/8] Creating wp-config.php..."
cp "$WEB_ROOT/wp-config-sample.php" "$WEB_ROOT/wp-config.php"
sed -i "s/database_name_here/$DB_NAME/" "$WEB_ROOT/wp-config.php"
sed -i "s/username_here/$DB_USER/" "$WEB_ROOT/wp-config.php"
sed -i "s/password_here/$DB_PASS/" "$WEB_ROOT/wp-config.php"

# Add unique WordPress salts.
SALT=$(curl -fsSL https://api.wordpress.org/secret-key/1.1/salt/ || true)
if [[ -n "$SALT" ]]; then
  python3 - "$WEB_ROOT/wp-config.php" <<'PY'
import sys, re
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    data = f.read()
# The salt text is passed through stdin by Bash below in the generated file replacement section.
PY
  tmp_salt="/tmp/wp-salts-$RANDOM.txt"
  printf '%s\n' "$SALT" > "$tmp_salt"
  python3 - "$WEB_ROOT/wp-config.php" "$tmp_salt" <<'PY'
import sys, re
config_path, salt_path = sys.argv[1], sys.argv[2]
with open(config_path, 'r', encoding='utf-8') as f:
    data = f.read()
with open(salt_path, 'r', encoding='utf-8') as f:
    salts = f.read().strip()
pattern = r"define\(\s*'AUTH_KEY'.*?define\(\s*'NONCE_SALT'.*?;"
data = re.sub(pattern, salts, data, flags=re.S)
with open(config_path, 'w', encoding='utf-8') as f:
    f.write(data)
PY
  rm -f "$tmp_salt"
fi

echo "[5/8] Creating Apache VirtualHost with /wp-admin restriction..."
ADMIN_RULES=""
for ip in "${ALLOWED_ADMIN_IPS[@]}"; do
  ADMIN_RULES+="        Require ip $ip"$'\n'
done

SERVER_ALIAS_LINE=""
if [[ -n "$WWW_ALIAS" ]]; then
  SERVER_ALIAS_LINE="    ServerAlias $WWW_ALIAS"
fi

cat > "$APACHE_CONF" <<APACHE
<VirtualHost *:80>
    ServerName $DOMAIN
$SERVER_ALIAS_LINE

    DocumentRoot $WEB_ROOT

    <Directory $WEB_ROOT>
        Options -Indexes +FollowSymLinks
        AllowOverride All
        DirectoryIndex index.php
        Require all granted
    </Directory>

    <Directory "$WEB_ROOT/wp-admin">
$ADMIN_RULES    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/${DOMAIN}_error.log
    CustomLog \${APACHE_LOG_DIR}/${DOMAIN}_access.log combined
</VirtualHost>
APACHE

echo "[6/8] Setting permissions..."
chown -R "$APACHE_USER:$APACHE_GROUP" "$WEB_ROOT"
find "$WEB_ROOT" -type d -exec chmod 755 {} \;
find "$WEB_ROOT" -type f -exec chmod 644 {} \;
chmod 640 "$WEB_ROOT/wp-config.php"

echo "[7/8] Enabling Apache site and required modules..."
a2enmod rewrite >/dev/null
a2ensite "$DOMAIN.conf" >/dev/null
apache2ctl configtest
systemctl reload apache2

echo "[8/8] SSL setup..."
if [[ "$INSTALL_SSL" == "yes" ]]; then
  if command -v certbot >/dev/null; then
    if [[ -n "$WWW_ALIAS" ]]; then
      certbot --apache -d "$DOMAIN" -d "$WWW_ALIAS" --redirect
    else
      certbot --apache -d "$DOMAIN" --redirect
    fi
  else
    echo "Certbot is not installed. Install it later with:"
    echo "sudo apt install certbot python3-certbot-apache"
  fi
else
  echo "Skipping SSL. Run Certbot later after DNS is ready."
fi

CRED_FILE="/root/${DOMAIN}-wordpress-db.txt"
cat > "$CRED_FILE" <<CREDS
Website: $DOMAIN
Business name: $BUSINESS_NAME
Admin email: $ADMIN_EMAIL
Web root: $WEB_ROOT
Apache config: $APACHE_CONF
Database name: $DB_NAME
Database user: $DB_USER
Database password: $DB_PASS
Allowed wp-admin IPs: ${ALLOWED_ADMIN_IPS[*]}
WordPress install URL: https://$DOMAIN/wp-admin/install.php
CREDS
chmod 600 "$CRED_FILE"

echo "=========================================="
echo " DONE BB BOI!"
echo "=========================================="
echo "Website folder: $WEB_ROOT"
echo "Apache config: $APACHE_CONF"
echo "Database: $DB_NAME"
echo "Database user: $DB_USER"
echo "Database password saved to: $CRED_FILE"
echo "Allowed /wp-admin IPs: ${ALLOWED_ADMIN_IPS[*]}"
echo "WordPress installer: https://$DOMAIN/wp-admin/install.php"
echo ""
echo "DNS reminder:"
echo "  $DOMAIN A record -> your public IP"
if [[ -n "$WWW_ALIAS" ]]; then
  echo "  $WWW_ALIAS A record -> your public IP"
fi
echo ""
echo "If SSL was skipped or failed because DNS is not ready, rerun later:"
if [[ -n "$WWW_ALIAS" ]]; then
  echo "sudo certbot --apache -d $DOMAIN -d $WWW_ALIAS --redirect"
else
  echo "sudo certbot --apache -d $DOMAIN --redirect"
fi
