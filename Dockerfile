FROM ghcr.io/cirruslabs/flutter:stable AS flutter-build

WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get
COPY . .
RUN flutter build web --release

FROM node:22-bookworm-slim

WORKDIR /app
ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=10000 \
    WEB_ROOT=/app/build/web \
    PRIVATE_DATA_DIR=/var/data

COPY package.json ./
COPY server/ ./server/
COPY --from=flutter-build /src/build/web ./build/web

EXPOSE 10000
CMD ["npm", "start"]
