# HM Infrastructure Showcase — 실서비스 단일 서버 운영기

> 외주 프로젝트로 **숙박시설(호텔·모텔·펜션) 매물 중개 웹서비스**를 단독으로 구축하고, 실제 사용 중인 서비스를 운영하며 겪은 인프라·안정성·보안 문제와, 그 경험을 바탕으로 만든 **Linux 운영 점검 도구**를 정리한 공개용 저장소입니다.
> 고객사의 포트폴리오 공개 동의를 받아 작성했습니다. 운영 소스·설정은 고객사 자산이므로 공개하지 않으며, 이 저장소의 코드는 **운영 환경과 분리해 새로 작성한 일반화 예제**입니다(가상 데이터, 테스트 포함).

- **기간**: 2025.11 ~ 현재(운영 중) · **형태**: 외주 프로젝트 · 단독 수행 · 실사용 서비스
- **담당**: 서버(OCI VM)·Nginx·HTTPS·PM2·MySQL 운영, 배포 자동화, DB 백업, 장애 대응, 기능 개발
- **개발 방식**: AI 코딩 도구(Claude Code 등)를 활용해 구현했고, 요구사항 정리·운영 판단·검증·배포는 직접 수행

## 핵심 역량과 검증된 결과

| 핵심 역량 | 근거 |
|---|---|
| 제한된 자원(클라우드 VM 1대)에서 Nginx + PM2 + MySQL 운영 | [docs/architecture.md](docs/architecture.md) |
| **Linux 운영 점검 자동화** — Load Average·메모리·디스크, systemd·프로세스·로컬 포트, Nginx 로그(gzip) 분석, 종료 코드 0/1/2 | [examples/linux-ops](examples/linux-ops) (Bash·Python, 테스트 8/8, CI에서 포트 정상 0 → 장애 1 재현) · [설계와 검증](docs/linux-operations.md) |
| GitHub Actions → SSH 배포 자동화 — 한계 분석 후 사전 점검·코드 백업·배포 후 검증을 운영에 적용(2026-11-27) | [docs/operations.md](docs/operations.md) · 별도 설계 예제 [examples/deploy](examples/deploy) (Mock 테스트 6/6, 운영 미적용) |
| DB 백업 — 정기 자동 백업, 임시 DB 복원 비교 | [docs/operations.md](docs/operations.md#db-백업) |
| 외부 공공 API 장애 대응 — IPv4 우선 DNS, 재시도 분류, 백오프 | [examples/resilient-http](examples/resilient-http) (테스트 6/6) |
| LLM 기능 비용·지연 통제 — DB 캐시(TTL·주소 변경 시 무효), 실패 시 기본 분석으로 대체 | [examples/ai-cache](examples/ai-cache) (테스트 7/7, 공개본은 입력 지문·동시 요청 합치기를 추가한 일반화 예제) |
| 개인정보·접근 제어 — 로그인 게이트, 공유 캐시 누출 차단, 보존기간 파기, 점검 모드 전환 검증 | [docs/security.md](docs/security.md) |
| 운영 코드 회귀 테스트 | 운영 저장소 `node:test` 455건 중 452 pass / 0 fail / 3 skip (2026-11-29 격리 환경 실행) |

## 대표 문제 해결 사례 — 로그인 전용 정보의 공유 캐시 노출 차단

로그인 사용자에게만 보여야 하는 매물 상세 응답이 공유 캐시에 저장될 수 있는 경로를 발견 → 해당 응답에 `Cache-Control: private, no-store` 적용, 비로그인 응답과 분리.

[이 사례 자세히 보기 →](docs/troubleshooting.md#3-로그인-전용-응답의-공유-캐시-노출-가능성-운영-커밋-근거)

[전체 운영 장애·개선 사례 보기 →](docs/troubleshooting.md) — 공공 API 재시도, 배포 중 포트 점유, 세션 만료 정책, 정적 파일 캐시 등 5건

## Linux Operations Toolkit — 운영 경험에서 나온 읽기 전용 점검 도구

기존 모니터링은 앱 응답·PM2 상태만 봐서, 디스크·메모리 같은 호스트 상태와 "프로세스는 있는데 포트가 안 열린" 상태를 따로 판정하지 못했습니다. 이를 나눠 점검하는 도구를 공개 저장소용으로 별도 구현했습니다.

- **판정 분리**: Load Average(CPU 사용률이 아님)를 코어 수로 정규화, 서비스 active / 프로세스 존재 / 로컬 TCP listening을 각각 판정
- **종료 코드 설계**: 0 정상, 1 기준 초과·대상 실패, 2 점검 불가 — "디스크 90%"와 "디스크를 확인 못 함"을 구분
- **CI에서 발견한 문제**: GitHub Actions(gawk)에서 `awk -v load=`가 내장 이름 충돌로 치명 오류 → mawk와의 차이를 재현하고 변수명 수정
- **검증 범위**: WSL2·GitHub Actions·Linux 컨테이너에서 검증. 실제 운영 서버에는 배포하지 않았고 Cron은 예시입니다

[설계·검증 문서 보기 →](docs/linux-operations.md)

## 아키텍처 (일반화)

```mermaid
flowchart LR
  user[사용자/관리자] -->|HTTPS 443| ngx[Nginx<br/>TLS 종료 · reverse proxy]
  subgraph VM[OCI Compute VM 1대 · Ubuntu]
    ngx -->|loopback| app[Node.js Express 5 + EJS<br/>PM2]
    app --> db[(MySQL<br/>매물·회원·문의·세션·로그)]
    mon[monitor 스크립트<br/>health · pm2 · 로그 키워드] -.-> app
    ret[개인정보 보존기간 파기 스크립트] -.-> db
  end
  app -->|재시도·백오프| ext[공공 API<br/>건축물대장·주소·지도]
  app -->|TTL 캐시| llm[LLM API]
  app --> bot[Turnstile 봇 검증]
  mon -->|알림| msg[메신저 알림]
  gh[GitHub Actions<br/>운영 브랜치 push] -->|scp + ssh| VM
```

## 운영하며 내린 결정

| 문제 | 결정 | 트레이드오프 |
|---|---|---|
| 작은 트래픽, 제한된 예산 | VM 1대에 웹·앱·DB 동거 | SPOF, 수직 확장만 가능, 백업 책임 직접 |
| 프로세스 관리·자동 재시작 | PM2 (`ecosystem.config.js`, `--env production`) | 단일 프로세스를 restart하므로 배포 중 짧은 중단이 생길 수 있음 |
| TLS·정적 파일·보안 헤더 | 앱 앞에 Nginx, 앱은 루프백(127.0.0.1)에만 바인딩 | 설정 파일을 서버에서 수동 관리 |
| 점검 중 운영 작업 | 사이트 전체를 점검 페이지로 전환하되 운영 작업 경로는 외부에 노출하지 않음. 전환 전 자동 검증, 실패 시 전환하지 않고 원복 | 운영자 접근 절차가 번거로움 |
| 세션 | DB 세션 스토어(메모리 스토어 미사용), 미체크 7일 유휴 만료 / 로그인 유지 30일 고정 | DB 부하 소폭 증가 |
| LLM 분석 비용 | DB 캐시 TTL 24h + 입력 변경 시 무효화 | 최신성 ↔ 비용 |

## 구현 범위

| 항목 | 상태 |
|---|---|
| 매물 검색(자연어 조건 파서, 지역·금액·유형), 상세, 문의, 회원 | 운영 중 |
| 관리자 매물 관리(공공 데이터 자동 채움) | 운영 중 |
| GitHub Actions 배포(운영 브랜치 push → 사전 점검 → 코드 백업 → 변경 파일 반영 → PM2 restart → 검증) | 운영 중 |
| 배포 검증 | 2026-11-27부터 사전 점검이나 배포 후 검증이 실패하면 job도 실패. 2026-12에 사전 점검이 배포를 2회 중단. 서버 내부 검증 실패 시 코드 자동 롤백을 구성했으나 **실제 발동 기록은 없음** |
| DB 백업 | 매일 자동 실행. 2026-12-10~22에 13회 연속 성공 기록 확인. 서버 외부 사본과 보관 기간은 **미확인**, 저장 위치는 비공개 |
| 재부팅 후 앱 자동 기동 | PM2 systemd 유닛 등록(enabled). **실제 재부팅으로는 검증하지 않음** |
| 시스템 저널 관리 | 상한 500MiB·최대 30일 설정. 2026-12-17 정리 후 약 3.9GiB → 136MiB, 2026-12-22 사용량 102.5MiB |
| 모니터링 | health/PM2/로그 키워드 → 메신저 알림 스크립트(중복 알림 억제 상태 파일) |
| 개인정보 보존기간 파기 | 1년 보존 대상 테이블 dry-run/실행 스크립트 + 테스트 |
| Nginx 로그 분석 보고서 | 과거 운영 서버에서 Python·Cron으로 실행해 보고서 생성 확인(코드·보고서 비공개) |
| Linux Operations Toolkit | 공개용으로 별도 구현, WSL2·CI 검증 — **운영 서버 미배포** ([examples/linux-ops](examples/linux-ops)) |

## 예제 실행

```bash
node --test examples/resilient-http/*.test.js examples/ai-cache/*.test.js   # 13 tests
bash examples/deploy/test.sh                                                 # 6 checks (mock pm2/curl)
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s examples/linux-ops/tests   # 8 tests
```

같은 테스트와 포트·로그 재현 점검을 [GitHub Actions](.github/workflows/test.yml)에서 실행합니다(테스트 전용, `contents: read`, Secrets·배포 없음).

## 공개 범위

고객사의 포트폴리오 공개 동의 범위 안에서, 운영 경험·일반화한 아키텍처·배포 자동화 설계·장애 분석 과정만 공개합니다.

- **포함**: 구성 방식과 그 이유, 배포 흐름의 문제 분석과 개선안, 장애 분석 과정, 운영 환경과 분리해 새로 작성한 예제와 테스트, Linux 점검 도구와 합성 데이터(TEST-NET 주소)
- **제외**: 고객사명, 도메인, 서버 주소, 실제 화면, 운영 설정 파일, 내부 API·관리자 구조, DB 상세 스키마, 매물·회원·문의 등 고객 데이터, 외부 API 키, 운영 보안 점검 결과, 운영 서버 로그와 생성된 분석 보고서

## 상세 문서

| 문서 | 볼 수 있는 내용 |
|---|---|
| [인프라 구성 상세](docs/architecture.md) | 단일 VM 구성, 요청 흐름, 한계 |
| [운영 및 배포 자동화 과정](docs/operations.md) | 현재 배포 흐름과 이전 방식의 문제, DB 백업, 자동 기동, 저널 관리, 모니터링, 점검 모드, 개인정보 보존 |
| [장애 원인 분석 및 해결 사례](docs/troubleshooting.md) | 5건, 근거 수준 표시 |
| [Linux 운영 점검 도구](docs/linux-operations.md) | 개발 배경, Bash·Python 선택, Load Average와 CPU 사용률, 종료 코드, gawk 충돌 수정, 로그 로테이션, 한계 |
| [보안 설계](docs/security.md) | 영역별 보안 통제와 정기 점검 방식(점검 결과는 비공개) |
| [테스트 및 검증 결과](docs/validation.md) | 운영 코드 회귀 테스트, 예제 테스트, 미확인 항목 |

## 저작권 및 이용 안내

© 2026 euneun023. 이 저장소의 문서와 예제 코드는 취업용 포트폴리오로 본인이 작성했습니다(AI 코딩 도구 활용).
오픈소스 프로젝트가 아니며 별도 라이선스를 부여하지 않습니다. 채용 검토를 위한 열람과 GitHub 이용약관이 허용하는 범위 외의 복제·수정·배포·상업적 이용은 허락하지 않습니다.
