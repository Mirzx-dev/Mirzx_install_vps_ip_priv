#!/usr/bin/env bash
set -e
# === KONFIGURASI ===
PANEL_PORT="33017"
APP_URL="http://10.20.247.138:33017"
DB_NAME="admin"
DB_USER="admin"
DB_PASS="admin321"
# ===================

apt update && apt upgrade -y
apt install -y software-properties-common curl git unzip redis-server mariadb-server nginx
add-apt-repository -y ppa:ondrej/php
apt update -y
apt install -y php8.3 php8.3-cli php8.3-fpm php8.3-mysql php8.3-gd php8.3-curl php8.3-xml php8.3-zip php8.3-mbstring php8.3-bcmath composer

systemctl enable --now mariadb
mysql -e "CREATE DATABASE IF NOT EXISTS ${DB_NAME};"
mysql -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASS}';"
mysql -e "GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'127.0.0.1';"
mysql -e "FLUSH PRIVILEGES;"

mkdir -p /var/www/pterodactyl
cd /var/www/pterodactyl
PANEL_VERSION=$(curl -s https://api.github.com/repos/pterodactyl/panel/releases/latest | grep -m1 '"tag_name"' | cut -d '"' -f4)
curl -L "https://github.com/pterodactyl/panel/releases/download/${PANEL_VERSION}/panel.tar.gz" -o panel.tar.gz
tar -xf panel.tar.gz
rm panel.tar.gz

cp .env.example .env
sed -i "s|^APP_URL=.*|APP_URL=${APP_URL}|" .env
sed -i "s|^DB_DATABASE=.*|DB_DATABASE=${DB_NAME}|" .env
sed -i "s|^DB_USERNAME=.*|DB_USERNAME=${DB_USER}|" .env
sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=${DB_PASS}|" .env

composer install --no-dev --optimize-autoloader
php artisan key:generate --force
php artisan migrate --seed --force
chown -R www-data:www-data /var/www/pterodactyl

cat > /etc/nginx/sites-available/pterodactyl.conf <<EOF
server {
    listen ${PANEL_PORT};
    server_name _;
    root /var/www/pterodactyl/public;
    index index.php;
    client_max_body_size 100m;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }
    location ~ \.php\$ {
        fastcgi_pass unix:/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        include fastcgi_params;
    }
}
EOF
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/pterodactyl.conf /etc/nginx/sites-enabled/
nginx -t
systemctl reload nginx

cat > /etc/systemd/system/pteroq.service <<EOF
[Unit]
Description=Pterodactyl Queue Worker
After=redis-server.service
[Service]
User=www-data
Group=www-data
WorkingDirectory=/var/www/pterodactyl
ExecStart=/usr/bin/php /var/www/pterodactyl/artisan queue:work --queue=high,standard,low --sleep=3 --tries=3
Restart=always
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now pteroq

(crontab -l 2>/dev/null | grep -v "pterodactyl/artisan schedule:run"; echo "* * * * * php /var/www/pterodactyl/artisan schedule:run >> /dev/null 2>&1") | crontab -

cd /var/www/pterodactyl
php artisan p:user:make --admin=1
