# Resolve the current backend container after a CD replacement.
resolver 127.0.0.11 valid=5s ipv6=off;
set $backend backend:8080;
proxy_http_version 1.1;
proxy_set_header Connection "";
proxy_set_header Host $host;
proxy_set_header Forwarded "";
proxy_set_header X-Forwarded-Host $host;
proxy_set_header X-Forwarded-Port $server_port;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-Prefix "";
proxy_set_header X-Forwarded-For $remote_addr;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_connect_timeout 3s;
proxy_read_timeout 10s;
add_header Cache-Control "no-store" always;

location ~ "^/api/v1/quotes/[0-9]{6}/stream$" {
    if ($request_method != GET) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
    proxy_buffering off;
    proxy_cache off;
    gzip off;
    # Backend sends a heartbeat every 15 seconds.
    proxy_read_timeout 45s;
}

location ~ "^/api/v1/(quotes/[0-9]{6}(/snapshot)?|bars/[0-9]{6}|market/(indices|ranking))$" {
    if ($request_method != GET) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
}
