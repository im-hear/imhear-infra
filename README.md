# ImHear 개발 서버

EC2 한 대에서 시세와 문서 저장소를 실행한다. DATA의 develop 기준 이미지와 계정을 사용한다.
백엔드는 선택 실행한다. 스키마 마이그레이션, Kafka 토픽 생성은 별도 단계다.

## EC2 최초 실행

저장소 루트에서 실행한다. /data는 별도 EBS 마운트여야 한다.
기존 데이터가 있다면 먼저 기존 비밀번호와 백업을 확인한다.

```bash
mountpoint /data &&
sudo mkdir -p /data/{mysql,postgres,redis,kafka} &&
sudo chown 1000:1000 /data/kafka &&
bash scripts/init-env.sh &&
sudo docker compose config -q &&
sudo docker compose up -d --wait --wait-timeout 180
sudo docker compose ps
```

Kafka 3.9.1의 appuser는 UID/GID 1000이다. 나머지 디렉터리는 공식 이미지가 초기화한다.
.env는 서버에서 한 번만 만들고 별도 보관한다. 기존 파일이 있으면 생성이 중단된다.
MySQL과 PostgreSQL은 빈 데이터 디렉터리에서만 초기 계정을 만든다.
.env만 변경해도 기존 DB 비밀번호는 변경되지 않는다. 비밀번호가 포함된 config 출력은 공유하지 않는다.

## 서비스 연결

같은 Compose의 data 네트워크에 참여하는 컨테이너에서 아래 주소를 사용한다.
외부 API를 호출하는 워커에는 별도로 외부 통신 가능한 네트워크도 연결한다.

| 주소 | 용도 | 접속 정보 |
| --- | --- | --- |
| mysql:3306 | 시세 | DB와 사용자 market_data, MYSQL_PASSWORD |
| postgres:5432 | 공시와 뉴스 | DB와 사용자 imhear_documents, DOCUMENT_PG_PASSWORD |
| redis:6379 | 시세 캐시 | default 사용자, REDIS_PASSWORD |
| kafka:9092 | 단일 KRaft 브로커 | 내부 평문 연결, 토픽은 DATA에서 생성 |

관리자 계정은 MySQL root와 PostgreSQL imhear_admin이다. 앱에는 관리자 비밀번호를 전달하지 않는다.
개발용 초기값으로 Kafka 로그 보존과 MySQL 바이너리 로그 만료를 각각 24시간으로 설정했다.
Redis는 128MB에 도달하면 메모리를 추가로 쓰는 요청을 거부할 수 있다.
실제 부하에서 메모리와 디스크 사용량을 확인한다. EBS 보존과 별도로 백업이 필요하다.

## 재실행 및 점검

```bash
mountpoint /data && sudo docker compose up -d --wait --wait-timeout 180
sudo docker compose ps
sudo docker stats --no-stream
df -h /data
```

## 백엔드 실행

기본 실행은 데이터 서비스 4개만 시작한다. 백엔드는 `backend` 프로필로 분리했다.
[BE #36](https://github.com/im-hear/imhear-backend/issues/36)의 main 게시가 성공한 뒤
EC2에서 실행한다. 기존 서버에서는 `.env`를 다시 생성하지 않는다.

### 최초 준비

`/opt/imhear/infra`에서 아래 명령으로 백엔드 설정 파일을 한 번만 복사한다.
이미 존재하면 기존 설정을 유지한다.

```bash
cd /opt/imhear/infra
test -e backend.env || install -m 600 backend.env.example backend.env
sudo docker compose --profile backend config -q
```

- `.env`에 `BACKEND_TAG`를 추가하지 않으면 `latest`를 사용한다. 특정 버전을 배포하려면
  BE의 main 게시 작업이 만든 40자리 커밋 SHA를 `BACKEND_TAG` 값으로 지정한다.
- `backend.env`에는 BE 기능 설정과 앱 전용 자격 증명만 넣는다. 두 환경 파일은 커밋하지 않는다.
  Redis 비밀번호는 기존 `.env`에서 가져온다. DB 관리자나 DATA 소유자 비밀번호를 복사하지 않는다.
- 기본값은 서버 기동 점검용이다. 시세와 문서 조회는 DATA 스키마와 별도 읽기 계정을 준비한 뒤
  `MARKET_DB_*`, `DOCUMENTS_DB_*`의 사용자와 비밀번호를 채우고 해당 기능을 켠다.
  회원 기능과 시세 이벤트 소비에는 별도 쓰기 스키마와 계정, 기능별 키 또는 토픽 준비가 필요하다.
- BE는 내부 `data`와 외부 통신용 `app` 네트워크를 사용한다. 데이터 서비스가 모두 healthy가 된 뒤 기동한다.
  JVM 힙은 128~384MiB, 컨테이너 한도는 768MiB이며 재시작 정책은 `unless-stopped`다.

비공개 GHCR 패키지는 읽기 권한이 있는 계정으로 인증한다. EC2에서 Docker를 sudo로 실행하므로
로그인도 같은 권한으로 한다. 인프라 저장소용 SSH 키는 이미지 인증에 쓰이지 않는다.

```bash
read -rp 'GitHub username: ' gh_user
read -rsp 'GHCR read token: ' gh_token
echo
printf '%s' "$gh_token" | sudo docker login ghcr.io -u "$gh_user" --password-stdin
unset gh_token
```

### 배포 및 점검

```bash
mountpoint /data &&
sudo docker compose pull backend &&
sudo docker compose up -d --wait --wait-timeout 240 backend &&
curl -fsS http://127.0.0.1:8080/actuator/health
sudo docker compose --profile backend ps -a
sudo docker stats --no-stream
```

호스트의 8080 포트는 루프백에만 바인딩한다. EC2 보안 그룹에 8080을 열지 않는다.
`healthy`와 응답의 `"status":"UP"`으로 기동을 확인한다. 비활성 기능의 DB 권한이나 데이터 조회는
별도로 검증한다. 이미지에는 헬스 체크용 curl이 필요하다.

기동에 실패하면 `sudo docker compose logs --tail 80 backend`로 원인을 확인한다.
로그를 공유하기 전 민감한 값을 제거한다. 이전 버전으로 복구하려면 `.env`에서
`BACKEND_TAG`를 이전에 정상 실행된 SHA로 바꾸고 배포 명령을 다시 실행한다.
BE만 중지할 때는 `sudo docker compose stop backend`를 사용한다.

## Nginx 시세 프록시 (선택)

기본 구성은 서버 내부에서 전달 경로를 점검할 때 사용한다. 호스트의
`127.0.0.1:8081`에서만 수신하고 `app` 네트워크로 `backend:8080`에 연결한다.
보안 그룹에 8081을 추가하지 않는다. 외부 공개 시 [HTTPS 운영 절차](tls/README.md)를 따른다. 아래 기본 명령으로 nginx를 재생성하면 외부 포트가 사라진다.

로컬에서 Docker Compose v2.24.4 이상, curl, Python 3으로 아래 테스트를 실행한다.
모의 백엔드와 임시 포트를 사용하며 종료 시 테스트 컨테이너와 네트워크를 정리한다.
백엔드 없이 시작한 뒤 시세 경로와 쿼리 전달, SSE 첫 이벤트 도착, 미허용 요청 차단을 검사한다.
다른 IP의 모의 백엔드로 교체한 뒤 프록시 재시작 없이 요청이 다시 성공하는지도 확인한다.

```bash
sh tests/proxy.sh
```

EC2에서는 이 변경을 반영하고 기존 백엔드가 실행 중일 때 아래 순서로 확인한다.
이미지를 교체하거나 데이터 서비스를 재시작할 필요가 없다.

```bash
cd /opt/imhear/infra
sudo docker compose --profile proxy config -q &&
sudo docker compose --profile proxy up -d --wait nginx &&
curl -fsS http://127.0.0.1:8081/healthz
curl -i http://127.0.0.1:8081/api/v1/quotes/005930
curl -i http://127.0.0.1:8081/actuator/health
```

- `/healthz`의 `ok`는 프록시 자체의 상태다. 백엔드 상태는 기존 8080에서 확인한다.
- 6자리 종목 코드의 현재가, 스냅샷, 분봉, SSE 스트림과 시장 지수·순위 GET만 전달한다.
  `/api/v1/market/indices`와 `/api/v1/market/ranking`은 두 경로만 허용한다.
  배포 전 8080에서 두 경로가 인증 없이 정상 응답하는 백엔드 버전인지 확인한다.
  시세 데이터가 없거나 기능이 꺼져 있으면 8080의 동일 경로 응답과 비교한다.
- 프록시의 `/actuator/health`는 404가 정상이다. 인증과 Swagger 경로도 차단한다.
- 백엔드 교체 시 Docker DNS 캐시는 최대 5초간 이전 주소를 가리킬 수 있다.
  이때 요청이 일시적으로 실패하거나 기존 SSE 연결이 끊길 수 있다.
- 설정을 변경하면 `sudo docker compose exec nginx nginx -t && sudo docker compose exec nginx nginx -s reload`로 적용한다.
  프록시만 중지하려면 `sudo docker compose stop nginx`를 실행한다.

## 키움 모의 시세

[수집기·Worker 구성과 백엔드 연결](MARKET.md)은 별도 Compose 파일로 선택 실행한다.

## 문서 DB와 벡터 검색 (#17)

기존 PostgreSQL 17.12와 같은 버전의 pgvector 이미지를 선택적으로 적용한다.
기존 DB 백업과 복원 리허설, 데이터 경로 및 아키텍처 확인 후 점검 시간에 실행한다.
기존 /data/postgres를 유지한다. DB 포트는 외부에 공개하지 않는다.
documents.env.example을 documents.env(권한 600)에 복사하고 서로 다른 긴 난수로 설정한다.
roles 재실행은 세 계정의 암호를 갱신한다. 새 역할 이름과 기존 역할이 겹치지 않는지 확인한다.

~~~sh
# 쓰기 작업 중지 및 백업 공간 확인 후, 실패하면 전환하지 않는다.
sh scripts/document-backup.sh /data/backups
docker compose -f compose.yaml -f compose.documents.yaml up -d --no-deps --wait postgres
(set -a; . ./documents.env; sh scripts/document-db.sh roles)
# DATA의 문서 및 RAG 마이그레이션을 기존 imhear_documents 소유자로 실행한 다음
sh scripts/document-db.sh grants
sh scripts/document-db.sh check
~~~

cosine_distance=0을 확인한다. 수집은 document_collector, 색인은 document_indexer,
검색은 rag_search 뷰 전용 document_reader를 사용한다. PostgreSQL을 재생성하는 배포에도
compose.documents.yaml을 포함한다. 원복 시 Worker를 중지하고 백업한 확장 설치 전
클러스터를 별도 경로에 복원해 확인한다. 데이터 볼륨을 삭제하지 않는다.


백업 스크립트는 역할의 암호 해시까지 포함한 pg_dumpall 결과를 전용 디렉터리에 보관한다.
저장소 밖의 접근 제한 경로를 사용하고 별도 보관소로 안전하게 복제한다.
네트워크가 없는 임시 컨테이너에 전체 SQL을 복원하고 PostgreSQL 버전, 문서 테이블 수,
vector 연산을 검사한다. 테이블별 데이터 일치 여부는 별도 확인한다.
복원 검사 시 추가 디스크와 컨테이너 메모리(최대 384 MiB)가 필요하다.
로컬에서는 sh tests/document-rollout.sh로 별도 볼륨에 표본을 넣어 전환을 검증한다.
빌드된 DATA 이미지 태그를 DATA_IMAGE로 지정하면 초기화와 권한 검사도 두 번 실행한다.
