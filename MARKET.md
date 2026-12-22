# 개발 서버 키움 모의 시세

기본 `compose.yaml`에 `compose.market.yaml`을 겹쳐 실행한다. 기존 인증·주문·프록시 설정은 유지한다.
수집기 한 개가 여러 종목을 구독한다. 팀원은 동일한 조회 API를 사용한다. 개인 주문·계좌 키는 사용하지 않는다.

## 사전 준비

1. DATA #49와 #50을 포함한 검증된 커밋의 Dockerfile로 서버 아키텍처에 맞는 이미지를 빌드한다.
   개발 EC2의 로컬 Docker에 준비한 후 INFRA의 기존 `.env`에
   `MARKET_DATA_IMAGE=imhear-market-data:<검증한 커밋 SHA>` 한 줄을 추가한다.
   기존 `.env`를 다시 생성하지 않는다. Redis 비밀번호는 기존 초기화 도구가 생성하는 hex 형식을 사용한다.
2. 키움 모의 API의 허용 IP에 서버의 실제 외부 송신 IP를 등록한다. 같은 키를 사용하는 다른 수집기를 먼저 정지한다.
3. 프로젝트 루트에서 아래를 실행한다. 기존 backend.env는 접근 권한을 유지해 별도 보관한다.

```bash
mountpoint /data && sudo install -d -o 10001 -g 10001 -m 700 /data/market-captures
test -e collector.env || install -m 600 collector.env.example collector.env
test -e backend.env || install -m 600 backend.env.example backend.env
```

`collector.env`에 서버용 키 한 세트와 수집할 6자리 종목 코드 1~10개를 설정한다.
기본 예시 수집 창은 서울 시각 08시 50분부터 15시 40분 전까지다. 거래소 공지에 맞게 조정한다.
임시 휴장일은 `MARKET_EXTRA_CLOSED=YYYY-MM-DD,YYYY-MM-DD` 형식으로 추가한다.
한 서버에서 동일한 캡처 디렉터리의 파일 잠금으로 중복 구독을 차단한다. 원문과 환경 파일은 공유하지 않는다.

## 초기화와 기동

`backend.env.example`의 시세 관련 항목만 기존 backend.env에 반영한다. 기능 스위치 세 개는 준비가 끝날 때까지 false로 둔다.
`MARKET_DB_PASSWORD`와 `QUOTE_EVENTS_DB_PASSWORD`에는 서로 다른 32바이트 난수를 64자리 hex로 넣는다.
전용 사용자는 각각 `imhear_market_read`, `imhear_quote_consumer`로 지정한다.
이벤트 DB URL과 그룹, 데이터셋은 예시와 맞춘다. 설정 전체를 터미널이나 CI 로그에 출력하지 않는다.

```bash
market_compose() {
    sudo docker compose -f compose.yaml -f compose.market.yaml "$@"
}
mountpoint /data &&
market_compose --profile backend config -q &&
market_compose up -d --wait --wait-timeout 180 mysql redis kafka &&
market_compose run --rm --no-deps market-init &&
sudo bash scripts/market-accounts.sh &&
market_compose up -d --wait --wait-timeout 180 market-collector
```

초기화는 DATA의 마이그레이션과 두 Kafka 토픽을 준비한다. 이후 기동 시에도 초기화 성공을 확인한다.
계정 스크립트는 최초 생성 후 기존 암호를 변경하지 않는다. 두 사용자 로그인이 실패하면 접속 정보와 기존 계정을 대조한다.
조회 계정에는 최신가·분봉·전일 종가 SELECT만 부여한다. 이벤트 계정은 전용 DB에서만 Flyway와 이벤트 처리를 수행한다.

수집 환경을 확인한 후 `backend.env`의 `MARKET_PIPELINE_ENABLED`, `QUOTE_EVENTS_ENABLED`,
`QUOTE_STREAM_ENABLED`를 모두 true로 바꾼다. 단일 SSE 게이트웨이만 사용한다.
기존 배포 이미지 태그를 확인한 뒤 백엔드만 재기동한다. 기동 중 일시적인 API 중단이 발생한다.

```bash
sudo docker compose --profile backend config -q &&
sudo docker compose up -d --no-deps --pull never --wait --wait-timeout 240 backend &&
curl -fsS http://127.0.0.1:8080/actuator/health
market_compose ps -a
curl -fsS http://127.0.0.1:8080/api/v1/quotes/005930
curl -N http://127.0.0.1:8080/api/v1/quotes/005930/stream
```

## 운영 확인과 복구

- 장중 현재가의 dataset, asOf, status를 확인하고 SSE snapshot 이후 새 quote.updated가 오는지 확인한다.
  프록시와 브라우저에서 같은 종목의 시각과 가격도 대조한다. 장외 대기나 heartbeat는 체결 검증이 아니다.
- collector의 health는 스케줄러와 자식 프로세스 상태만 의미한다. 개장 중 수신 공백은
  `market_compose logs --tail 100 market-collector`와 최근 시세 기준 시각을 함께 본다.
  DATA의 제한된 재접속이 소진되거나 인증·구독에 실패하면 그날은 자동 재실행하지 않는다.
  원인을 해소한 뒤 `market_compose up -d --no-deps --force-recreate market-collector`로 다시 시작한다.
- `market_compose exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server kafka:9092 --all-groups --describe`로 지연을 본다.
  MySQL에서 `SELECT COUNT(*) FROM market_data.processing_outbox WHERE dataset='live-kiwoom-paper' AND sent_at IS NULL`로 대기 건수를 확인한다.
- Docker 재기동 시 장기 서비스는 unless-stopped 정책을 따른다. 재부팅 후 마운트와 각 서비스 상태를 점검한다.
  `df -h /data`, `sudo docker stats --no-stream`으로 캡처 누적과 자원 여유를 점검한다. 원문은 자동 삭제하지 않는다.
- 복구 시 `market_compose stop market-collector` 후 잔여 이벤트 처리를 확인하고
  `market_compose stop market-raw market-process market-outbox`를 실행한다. 백업한 backend.env를 복원한 뒤 위 백엔드 재기동 및 헬스체크를 반복한다.
  DB·토픽·볼륨은 보존한다.

## 전일 종가 자동 등록 (#13)

기본 기동에서는 `reference` 프로필을 제외한다. 서버 전용 모의 키가 준비되기 전에는
기존 Worker만 운영한다. 별도 `reference.env` 없이 기본 구성을 검증할 수 있다.
서버 전용 키와 허용 IP가 준비되면 다음 순서로 활성화한다.

1. DATA develop의 `7b171c2` 또는 #50을 포함한 후속 커밋으로 빌드한 이미지에
   `market-reference` 명령이 있는지 확인한다. 기존 `.env`의 `MARKET_DATA_IMAGE`를
   검증한 태그로 고정하고 기존 MySQL 및 market-init 초기화 성공을 확인한다.
2. 기존 `collector.env`의 서버 모의 키, `MARKET_SYMBOLS`, `MARKET_EXTRA_CLOSED`를
   그대로 공유한다. 개인 키나 DB 암호를 이 파일에 추가하지 않는다.
3. 전용 파일을 최초 한 번 생성하고 계정을 설정한다. 기존 암호는 자동으로 교체하지 않는다.
   아래 명령은 앞에서 정의한 market_compose 함수를 사용한다.

```bash
test -e reference.env || (umask 077; set -C; printf 'MYSQL_PASSWORD=%s\n' "$(openssl rand -hex 32)" > reference.env)
sudo bash scripts/market-reference-account.sh &&
market_compose --profile reference config -q &&
market_compose up -d --no-deps market-reference
market_compose logs --tail 30 market-reference
```

MySQL 8.4에서 DATA의 `SELECT ... FOR UPDATE`는 SELECT와 INSERT만으로 실패한다.
전용 계정은 `processing_reference`에 SELECT, INSERT 및 symbol 열의 UPDATE 권한만 갖는다.
이 계정으로 종목 코드는 변경 가능하므로 인증 정보를 다른 프로세스와 공유하지 않는다.
Worker는 기존 값을 변경하지 않으며 가격 수정·행 삭제 권한은 부여하지 않는다.

- 매 거래일 한국 시간 08시 30분에 실행한다. 그 이후 재기동하면 당일분을 재검사한다.
  주말·휴장일에는 조회하지 않는다. 등록된 값이 같으면 유지하며 충돌하면 실패를 기록한다.
- 종목별 `registered`, `retry`, `failed` 로그를 확인한다. 당일 실패한 종목은 원인 해소 후
  `market_compose run --rm --no-deps market-reference 005930`으로 다시 실행한다.
  설정된 종목만 지정할 수 있다. 종목을 생략하면 예약 실행 모드가 되므로 주의한다.
- 체결 수집과 별도로 재시작한다. 중단은 `market_compose stop market-reference`,
  재개는 `market_compose up -d --no-deps market-reference`를 사용한다.
  Docker 재시작 후 `market_compose --profile reference ps`와 당일 로그를 확인한다.
- 당일 체결 후 현재가 API의 `previousCloseStatus=AVAILABLE`과 종목 상세의 등락 금액·등락률을 대조한다.

## 로컬 회귀 검사

DATA 환경에서 `python tests/market_session.py`와 `python tests/market_reference.py`로 거래일, 종료 처리와 예약 인자를 검증한다.
`MARKET_DATA_IMAGE=imhear-market-data:<태그> bash tests/market.sh`는 별도 Compose 프로젝트에서
가짜 키와 임시 볼륨을 사용한다. 외부 통신과 실제 구독을 차단하고 초기화 재실행, DB 권한, Kafka 토픽과 서비스 기동을 검사한다.

## 과거 분봉 초기 복구와 장후 재수집 (#15)

기본 프로필은 그대로 둔다. DATA #59를 포함한 이미지, BE #68과 FE #96이 준비된 뒤 적용한다.
서버 모의 키가 없으면 초기화와 권한 확인까지만 가능하다. 개인 키는 사용하지 않는다.

1. `MARKET_DATA_IMAGE`를 검증된 DATA 이미지로 고정한다. MySQL, market-init과
   `scripts/market-accounts.sh`에서 생성한 기존 조회 계정이 준비되어야 한다.
2. 앞에서 정의한 market_compose를 사용한다. DB 초기화 전용 컨테이너에 키움 키는 주입하지 않는다.

```bash
test -e history.env || (umask 077; set -C; printf 'MYSQL_PASSWORD=%s\n' "$(openssl rand -hex 32)" > history.env)
market_compose --profile history config -q &&
market_compose run --rm --no-deps market-history-init &&
sudo bash scripts/market-history-account.sh
```

3. 이력 전용 계정은 processing_bars 조회, market_rest_bars 조회·등록만 가능하다.
   BE 조회 계정에는 market_rest_bars SELECT만 추가한다. FE 배포 전에는
   `backend.env`의 `MARKET_MINUTE_HISTORY_ENABLED=false`를 유지한다.
4. 서버 전용 `collector.env`의 종목, 모의 키와 임시 휴장일을 확인하고 실행한다.

```bash
market_compose up -d --no-deps market-backfill
market_compose logs --tail 50 market-backfill
```

기동 시 최근 일주일을 한 번 조회하고 매 거래일 한국 시간 20시 10분 이후 재조회한다.
거래일과 무관하게 08시부터 09시 전까지는 전일 종가와 개장 구독을 위해 기동 작업을 연기한다.
재시작해도 이미 저장한 분은 다시 추가하지 않는다. 동시 복구는 MySQL 잠금으로 제한하고
DATA에서 요청 간격과 일시 오류 재시도를 관리한다. 종목별 first, last, inserted와 종료값을 확인한다.
다른 수집기와 같은 키의 총 호출량은 별도로 확인한다. 전일 종가 수동 실행과 겹치지 않게 한다.

- 특정 종목 재실행은 `market_compose exec -T market-backfill python /app/market-backfill.py 000660`.
  등록된 종목만 지정한다. 08~09시에는 수동 실행도 거부한다.
- 저장 확인 후 기존 backend.env의 `MARKET_MINUTE_HISTORY_ENABLED=true`를 반영하고
  백엔드만 재기동한다. 1주 차트에서 5분봉과 이전 거래일, 최신 체결을 확인한다.
- 복구를 중지하려면 `market_compose stop market-backfill`을 실행한다. 조회 전환을 취소하려면
  위 스위치를 false로 돌리고 백엔드만 재기동한다. 기존 DB와 실시간 Worker는 유지한다.
