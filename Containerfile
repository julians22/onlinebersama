# STAGE 1: Build JS
FROM node:20-alpine AS frontend-builder
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
RUN npm run build

# STAGE 2: PHP-FPM (Compile PHP 8.3.38 dari source)
FROM alpine:3.20

# Buat user/group www-data (UID/GID 82 standar Alpine PHP)
RUN addgroup -g 82 -S www-data 2>/dev/null || true \
    && adduser -u 82 -D -S -G www-data www-data 2>/dev/null || true

# 1. Install build dependencies sementara
RUN apk add --no-cache --virtual .build-deps \
    autoconf dpkg-dev dpkg file g++ gcc libc-dev make pkgconf re2c \
    curl xz tar \
    curl-dev openssl-dev libxml2-dev sqlite-dev oniguruma-dev \
    icu-dev libpng-dev libzip-dev zlib-dev

# 2. Download & compile PHP 8.3.38 dari php.net
ENV PHP_VERSION=8.3.38
RUN mkdir -p /usr/local/etc/php/conf.d /usr/local/etc/php-fpm.d \
    && curl -fsSL "https://www.php.net/distributions/php-${PHP_VERSION}.tar.xz" -o php.tar.xz \
    && mkdir -p /usr/src/php \
    && tar -Jxf php.tar.xz -C /usr/src/php --strip-components=1 \
    && rm php.tar.xz \
    && cd /usr/src/php \
    && ./configure \
        --with-config-file-path=/usr/local/etc/php \
        --with-config-file-scan-dir=/usr/local/etc/php/conf.d \
        --enable-fpm \
        --with-fpm-user=www-data \
        --with-fpm-group=www-data \
        --with-pdo-mysql=mysqlnd \
        --with-mysqli=mysqlnd \
        --enable-intl \
        --enable-gd \
        --with-zip \
        --with-openssl \
        --with-zlib \
        --with-curl \
        --enable-mbstring \
        --enable-opcache \
    && make -j"$(nproc)" \
    && make install \
    && cd / && rm -rf /usr/src/php \
    && apk del .build-deps

# 3. Install runtime libraries & tools yang dibutuhkan aplikasi
RUN apk add --no-cache \
    icu-libs libpng libzip zlib openssl curl libxml2 sqlite-libs oniguruma \
    git unzip

# 4. Konfigurasi dasar PHP-FPM agar listen di port 9000 (seperti image resmi php:fpm)
RUN printf "[global]\ndaemonize = no\n\n[www]\nuser = www-data\ngroup = www-data\nlisten = 9000\npm = dynamic\npm.max_children = 5\npm.start_servers = 2\npm.min_spare_servers = 1\npm.max_spare_servers = 3\n" > /usr/local/etc/php-fpm.conf

COPY --from=docker.io/library/composer:latest /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html
COPY . .
# Ambil hasil build JS dari stage 1
COPY --from=frontend-builder /app/public/build ./public/build

RUN echo "session.upload_progress.enabled = Off" > /usr/local/etc/php/conf.d/disable-upload-progress.ini

RUN composer install --no-dev --optimize-autoloader --no-interaction
RUN mkdir -p storage bootstrap/cache && \
    chown -R www-data:www-data /var/www/html/storage /var/www/html/bootstrap/cache && \
    chmod -R 775 /var/www/html/storage /var/www/html/bootstrap/cache

EXPOSE 9000
CMD ["php-fpm", "-F"]
