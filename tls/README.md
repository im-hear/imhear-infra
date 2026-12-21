# 고정 IPv4를 사용하는 공개 API

기본 Compose는 내부용이다. EC2에서만 `compose.https.yaml`을 함께 적용한다.
기존 `127.0.0.1:8081`은 내부 시세 프록시로 유지하며 공개 HTTP는 컨테이너의
8088, HTTPS는 443으로 분리한다. 인증서가 없을 때도 내부 상태 검사와 HTTP-01이 동작한다.

## 적용 전

- 서울 리전 EC2에서 imhear-dev의 현재 퍼블릭 IPv4와 탄력적 IP 연결 대상을 대조한다.
  아래 예시 IP는 변경 시 교체한다. EC2 내부 사설 IP나 Tailscale IP를 사용하지 않는다.
- 연결된 보안 그룹에서 TCP 80과 443만 웹 공개용으로 허용한다(IPv4 `0.0.0.0/0`).
  80은 갱신에도 필요하다. SSH와 Tailscale 설정은 유지한다. 8080, 8081, 8088,
  MySQL, PostgreSQL, Redis, Kafka 포트는 열지 않는다. 기존 80/443 점유 여부도 확인한다.
- EC2 Ubuntu에 Docker Compose v2.24.4+, Python 3, OpenSSL 3+, flock, systemd가 필요하다.
  저장소를 /opt/imhear/infra에 반영하고 기존 .env, backend.env(600)와 /data를 보존한다.
  systemd가 root로 실행할 스크립트, Compose, 환경 파일의 쓰기 권한은 관리자에게만 준다.
- 공개 전에 백엔드의 허용 Origin, 세션 쿠키, CSRF, 회원별 계좌 권한과 요청 제한을 검토한다.
  클라이언트가 직접 IP로 접근할 수 있다. Vercel을 거쳤다고 가정해 인증을 생략하지 않는다.
- 먼저 로컬에서 `sh tests/proxy.sh`와 `bash tests/https.sh`를 실행한다. 후자는 OpenSSL 3,
  Docker와 Python 3으로 임시 IP 인증서를 만들고 루프백에서 모의 서버를 검증한다.
  공인 CA 발급과 외부 방화벽 검증은 포함하지 않는다.

## 첫 발급

[Let's Encrypt 약관](https://letsencrypt.org/repository/)에 동의할 권한이 있는 관리자가 진행한다.
staging과 issue는 Certbot의 약관 동의 옵션을 사용한다. 메일에는 운영 연락처를 넣는다.
[IP 인증서 안내](https://letsencrypt.org/2026/03/11/shorter-certs-certbot/)에 따라
Certbot 5.4.0의 webroot와 shortlived 프로필을 사용한다.

```bash
cd /opt/imhear/infra
export PUBLIC_IP=13.125.117.165
read -rp 'ACME email: ' ACME_EMAIL
export ACME_EMAIL
sudo docker compose -f compose.yaml -f compose.https.yaml --profile proxy --profile acme config -q
sudo env PUBLIC_IP="$PUBLIC_IP" bash scripts/https.sh bootstrap
curl -fsS http://127.0.0.1:8081/healthz
```

bootstrap은 고정 IP로 리다이렉트하는 HTTP 설정을 만들고 nginx만 기동한다.
첫 발급 전에는 443 연결이 실패한다. 외부에서 HTTP 도달 여부를 확인한 뒤
아래 순서로 진행한다. staging은 테스트 CA로 검증하고 인증서를 저장하지 않는다.

```bash
sudo env PUBLIC_IP="$PUBLIC_IP" ACME_EMAIL="$ACME_EMAIL" bash scripts/https.sh staging &&
sudo env PUBLIC_IP="$PUBLIC_IP" ACME_EMAIL="$ACME_EMAIL" bash scripts/https.sh issue
```

/var/lib/imhear-tls에 설정, ACME 계정 및 인증서가 남는다. 이 디렉터리는 서버 밖에
공유하지 않는다. Nginx에는 live와 archive만 읽기 전용으로 전달한다.
갱신 시 심볼릭 링크가 바뀌므로 인증서 개별 파일을 마운트하지 않는다.

## 자동 갱신

```bash
printf 'PUBLIC_IP=%s\n' "$PUBLIC_IP" | sudo tee /etc/imhear-tls.env >/dev/null
sudo chmod 600 /etc/imhear-tls.env
sudo install -m 644 tls/imhear-renew.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now imhear-renew.timer
sudo systemctl start imhear-renew.service
sudo systemctl list-timers imhear-renew.timer
sudo journalctl -u imhear-renew.service -n 40 --no-pager
```

약 6일짜리 인증서를 6시간마다 확인한다. 갱신 시점은 Certbot이 결정한다.
디스크와 실제 443의 인증서 지문이 다르면 nginx -t 후 reload하고 다시 비교한다.
갱신 오류, 지문 불일치, 만료까지 48시간 이내이면 서비스가 실패한다.
`systemctl --failed`와 journal을 모니터링한다. 외부 알림은 별도 연동이 필요하다.
실패 시 EIP 연결, 80 접근, 시스템 시각, 디스크 및 인증서 권한을 확인한다.
수정 후 `sudo systemctl restart imhear-renew.service`로 재시도한다. 강제 발급 반복은 피한다.

## 외부 검증과 복구

EC2 외부에서 인증서 검증을 켠 채 실행한다.

```bash
IP=13.125.117.165
curl -i "http://$IP/api/v1/auth/csrf"
curl -i "https://$IP/api/v1/auth/csrf"
curl -i "https://$IP/api/v1/quotes/005930"
curl -i "https://$IP/actuator/health"
curl -i "https://$IP/swagger-ui/index.html"
curl -i -X POST "https://$IP/api/v1/quotes/005930"
curl -N --max-time 35 "https://$IP/api/v1/quotes/005930/stream"
```

HTTP는 308, HTTPS CSRF는 백엔드와 같은 응답, 관리 경로는 404, 잘못된 메서드는 405를 기대한다.
시세 기능이 꺼져 있으면 503 본문을 EC2의 8080 응답과 대조한다. 스트림 활성화 후 첫 이벤트와
heartbeat를 확인한다. CD 직후에는 Docker DNS 캐시가 바뀌는 5초 이후 다시 확인한다.
공개 범위는 nginx/snippets의 GET 시세·차트·문서·회원·모의계좌 조회와 인증·초안 POST다.
주문 전송은 제외한다. 접근 로그에는 메서드, 상태, 처리 시간만 남긴다.

```bash
cd /opt/imhear/infra
sudo docker compose -f compose.yaml -f compose.https.yaml --profile proxy exec nginx nginx -t &&
sudo docker compose -f compose.yaml -f compose.https.yaml --profile proxy exec nginx nginx -s reload
```

템플릿 변경 시 bootstrap으로 HTTP를 반영하고, HTTPS 템플릿은 아래처럼 다시 렌더링한다.

```bash
sudo env PUBLIC_IP="$PUBLIC_IP" bash scripts/https.sh reload
```

공개를 중단하려면 보안 그룹의 웹 공개 규칙을 회수하고 타이머를 중지한 뒤
`sudo docker compose --profile proxy up -d --no-deps --wait nginx`로 내부 전용 구성을 복구한다.
데이터 서비스와 백엔드는 재생성하지 않는다.

## FE 인계

공개 원본은 `https://<EIP>/api/v1/...`이다. FE 레포에서 [Vercel 외부 Rewrite](https://vercel.com/docs/routing/rewrites)를
SPA fallback보다 먼저 적용한다. Preview에서 IP 원본 TLS 연결, 쿼리, Cookie/Set-Cookie,
Origin, CSRF 헤더, SSE 전달을 검증한 뒤 전환한다. 브라우저는 동일 출처 /api 경로를 사용한다.
백엔드 APP_ALLOWED_ORIGINS와 MEMBER_PASSKEY_ORIGIN에는 확정된 FE HTTPS 주소,
MEMBER_PASSKEY_RP_ID에는 해당 FE 호스트명을 설정한다. 실제 로그인과 데이터 활성화는 별도 검증한다.
