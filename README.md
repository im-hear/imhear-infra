# ImHear 개발 서버

EC2 한 대에서 시세와 문서 저장소를 실행한다. DATA의 develop 기준 이미지와 계정을 사용한다.
애플리케이션, 스키마 마이그레이션, Kafka 토픽 생성은 별도 단계다.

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
