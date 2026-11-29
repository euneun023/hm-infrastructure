# Linux Operations Toolkit

Linux 호스트의 자원·서비스·포트 상태와 Nginx access log를 **읽기 전용**으로 점검하는 Bash·Python 도구입니다.
HM 서비스 운영 경험을 바탕으로 이 공개 저장소용으로 별도 구현했으며, **WSL2(Ubuntu 24.04)와 GitHub Actions에서만 검증했고 실제 운영 서버에는 배포하지 않았습니다.**

설계 배경, Load Average와 CPU 사용률의 차이, 종료 코드 설계, GNU awk 이름 충돌 수정 과정은 [docs/linux-operations.md](../../docs/linux-operations.md)에 있습니다.

## 구성

| 파일 | 역할 | 언어 |
|---|---|---|
| [`health-check.sh`](health-check.sh) | 1분 Load Average ÷ CPU 코어 수, 메모리(`MemAvailable` 기준), 디스크 사용률 | Bash |
| [`service-port-check.sh`](service-port-check.sh) | systemd 서비스 active 여부, 프로세스 존재, 로컬 TCP listening 포트 | Bash |
| [`nginx-log-report.py`](nginx-log-report.py) | Nginx combined access log(일반·`.gz`)의 상태 코드, IP, HTTP 429, User-Agent 분류, 요청 경로 집계 | Python 표준 라이브러리 |
| [`tests/`](tests) | 단위·통합 테스트 8건(가짜 `systemctl`/`pgrep`/`ss`, 합성 로그) | Python `unittest` |
| [`samples/access.sample.log`](samples/access.sample.log) | 문서용 TEST-NET 주소(RFC 5737)만 쓴 합성 로그 8줄 | — |

## 요구 사항
- Linux, Bash 4 이상, `awk`(GNU awk·mawk 모두 확인), `df`, `getconf` 또는 `nproc`
- 서비스·프로세스·포트 점검: `systemctl`, `pgrep`, `ss`(`iproute2`)
- 로그 분석·테스트: Python 3.10 이상, 외부 패키지 없음

## 실행 (저장소 루트에서)

```bash
# 1. 자원 점검 (기본 기준: 메모리·디스크 80/90%, 1분 load/core 1.0/2.0 — 일반 기본값이며 운영 임계치가 아님)
bash examples/linux-ops/health-check.sh
bash examples/linux-ops/health-check.sh --disk-path /var
WARN_MEMORY_PCT=75 CRIT_MEMORY_PCT=90 bash examples/linux-ops/health-check.sh

# 2. 서비스·프로세스·포트 점검 (대상은 예시 — 실제 서버 구성에 맞게 지정)
bash examples/linux-ops/service-port-check.sh --service nginx --process node --port 80 --port 443 --port 8080

# 3. Nginx access log 분석 (원본 로그는 읽기만 함)
python3 examples/linux-ops/nginx-log-report.py --log examples/linux-ops/samples/access.sample.log --stdout-only
python3 examples/linux-ops/nginx-log-report.py --log /var/log/nginx/access.log.1.gz --out-dir examples/linux-ops/reports
```

- 포트 점검은 **로컬 TCP listening 상태**만 확인합니다. 방화벽·DNS·TLS·외부 경로를 거친 서비스 가용성은 검증하지 않습니다.
- User-Agent 분류는 **문자열 키워드 기준**입니다. `Googlebot`이라고 적혀 있어도 실제 검색 크롤러인지, `python-requests`라도 악의적인지 판단하지 않습니다.
- 생성된 보고서에는 IP와 요청 경로가 들어가므로 `reports/`는 Git 추적에서 제외되어 있습니다.

## 종료 코드

| 코드 | 의미 | 예 |
|---|---|---|
| `0` | 점검 정상 / 로그 분석 성공 | 모든 항목 PASS |
| `1` | 점검 대상이 기준을 벗어남 | 메모리 WARN·CRIT, 포트 미listening, 프로세스 없음 |
| `2` | 점검 자체를 할 수 없음 | 잘못된 인자, `ss` 없음, 로그 파일 없음, `/proc` 읽기 실패 |

## Cron 예시 (문서 예시 — 실제 운영 서버에 적용하지 않음)

```cron
# 10분마다 자원·서비스·포트 상태를 기록. 경로·서비스명·포트는 대상 서버에 맞게 변경
*/10 * * * * cd /opt/linux-ops && { bash health-check.sh; bash service-port-check.sh --service nginx --port 80 --port 443; } >> "$HOME/linux-ops-check.log" 2>&1
```

로그 분석은 매번 파일 전체를 다시 읽으므로 기본 Cron 작업에 넣지 않고 필요할 때 실행하는 방식으로 둡니다.

## 테스트

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s examples/linux-ops/tests -v   # 8 tests
bash -n examples/linux-ops/health-check.sh examples/linux-ops/service-port-check.sh
```

CI([`.github/workflows/test.yml`](../../.github/workflows/test.yml))는 위 테스트에 더해 임시 HTTP 서버로 포트 정상(종료 코드 0)·중지 후 장애(종료 코드 1), 합성 로그 일반·gzip 분석(각 8건, 파싱 실패 0건)을 확인합니다.

## 안전 범위
- 프로세스 종료, 서비스 재시작, Nginx·방화벽 설정 변경, DB 접속을 하지 않습니다.
- 알림을 보내지 않습니다. 후속 처리는 종료 코드를 보고 호출 측(Cron·CI)이 결정합니다.
