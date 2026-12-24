# Canto's web app with its server. The workflow puts the files here first.
FROM gcr.io/distroless/cc-debian12:nonroot
ARG TARGETARCH
COPY canto-server-$TARGETARCH /canto-server
COPY web /web
ENV CANTO_FILES=/web CANTO_PORT=8080
EXPOSE 8080
ENTRYPOINT ["/canto-server"]
