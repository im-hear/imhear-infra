# Only expose documented collection, authentication and paper-account methods.
location ~ "^/api/v1/(charts/[0-9]{6}|news|disclosures|companies|auth/(csrf|passkeys/flow)|members/(me|security/passkeys)|accounts)$" {
    if ($request_method != GET) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
}

location ~ "^/api/v1/auth/(register|email-verifications(/confirm)?|login|refresh|logout|logout-all|password/(signup|login|reset)|passkeys/(email(/confirm)?|signup/options|recover/options|register|login(/options)?))$" {
    if ($request_method != POST) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
}

location ~ "^/api/v1/members/security/(passkeys|recovery-codes)/(options|confirm)$" {
    if ($request_method != POST) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
}

location ~ "^/api/v1/accounts/[0-9a-fA-F-]{36}/(balance|holdings|order-capacity|order-drafts/[0-9a-fA-F-]{36})$" {
    if ($request_method != GET) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
}

location ~ "^/api/v1/accounts/[0-9a-fA-F-]{36}/order-drafts$" {
    if ($request_method != POST) { return 405; }
    proxy_pass http://$backend$uri$is_args$args;
}

location / { return 404; }
