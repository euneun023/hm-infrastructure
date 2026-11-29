# HM Infrastructure Showcase — 실서비스 단일 서버 운영기

> 고객사의 **숙박시설(호텔·모텔·펜션) 매물 중개 웹서비스**를 1인으로 개발·배포·운영하며 겪은 인프라·안정성·보안 문제를 정리한 공개용 저장소입니다.
> 고객사의 포트폴리오 공개 동의를 받아 작성했습니다. 운영 소스·설정은 고객사 자산이므로 공개하지 않으며, 이 저장소의 코드는 **운영 환경과 분리해 새로 작성한 일반화 예제**입니다(가상 데이터, 테스트 포함).

- **기간**: 2025.11 ~ 현재(운영 중) · **형태**: 고객사 의뢰 웹서비스, 1인 개발·배포·운영
- **담당**: 서버(OCI VM)·Nginx·HTTPS·PM2·MySQL 운영, 배포 자동화, 장애 대응, 기능 개발
- **개발 방식**: AI 코딩 도구(Claude Code 등)를 활용해 구현했고, 요구사항 정리·운영 판단·검증·배포는 직접 수행

## 핵심 역량과 검증된 결과

| 핵심 역량 | 근거 |
|---|---|
| 제한된 자원(클라우드 VM 1대)에서 Nginx + PM2 + MySQL 운영 | [docs/architecture.md](docs/architecture.md) |
| GitHub Actions → SSH 배포 자동화와 그 한계 분석, 개선안 구현 | [examples/deploy](examples/deploy) (Mock 테스트 6/6) |
| 외부 공공 API 장애 대응 — IPv4 우선 DNS, 재시도 분류, 백오프 | [examples/resilient-http](examples/resilient-http) (테스트 6/6) |
| LLM 기능 비용·지연 통제 — DB 캐시(TTL·주소 변경 시 무효), 실패 시 기본 분석으로 대체 | [examples/ai-cache](examples/ai-cache) (테스트 7/7, 공개본은 입력 지문·동시 요청 합치기를 추가한 일반화 예제) |
| 개인정보·접근 제어 — 로그인 게이트, 공유 캐시 누출 차단, 보존기간 파기, 점검 모드 전환 검증 | [docs/security.md](docs/security.md) |
| 운영 코드 회귀 테스트 | 운영 저장소 `node:test` 455건 중 452 pass / 0 fail / 3 skip (2026-11-29 격리 환경 실행) |

## 대표 문제 해결 사례 — 로그인 전용 정보의 공유 캐시 노출 차단

로그인 사용자에게만 보여야 하는 매물 상세 응답이 공유 캐시에 저장될 수 있는 경로를 발견 → 해당 응답에 `Cache-Control: private, no-store` 적용, 비로그인 응답과 분리.

[이 사례 자세히 보기 →](docs/troubleshooting.md#3-로그인-전용-응답의-공유-캐시-노출-가능성-운영-커밋-근거)

[전체 운영 장애·개선 사례 보기 →](docs/troubleshooting.md) — 공공 API 재시도, 배포 중 포트 점유, 세션 만료 정책, 정적 파일 캐시 등 5건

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
| 프로세스 관리·자동 재시작 | PM2 (`ecosystem.config.js`, `--env production`) | 무중단 reload 대신 delete/start를 써 배포 중 짧은 중단 발생(개선안 제시) |
| TLS·정적 파일·보안 헤더 | 앱 앞에 Nginx, 앱은 루프백(127.0.0.1)에만 바인딩 | 설정 파일을 서버에서 수동 관리 |
| 점검 중 운영 작업 | 사이트 전체를 점검 페이지로 전환하되 운영 작업 경로는 외부에 노출하지 않음. 전환 전 자동 검증, 실패 시 전환하지 않고 원복 | 운영자 접근 절차가 번거로움 |
| 세션 | MySQL 세션 스토어(메모리 스토어 미사용), 미체크 7일 유휴 만료 / 로그인 유지 30일 고정 | DB 부하 소폭 증가 |
| LLM 분석 비용 | DB 캐시 TTL 24h + 입력 변경 시 무효화 | 최신성 ↔ 비용 |

## 구현 범위

| 항목 | 상태 |
|---|---|
| 매물 검색(자연어 조건 파서, 지역·금액·유형), 상세, 문의, 회원 | 운영 중 |
| 관리자 매물 관리(공공 데이터 자동 채움) | 운영 중 |
| GitHub Actions 배포(운영 브랜치 push → scp → ssh → PM2) | 운영 중 |
| 배포 헬스체크 | **실패해도 job이 성공으로 끝남** → 개선안 [examples/deploy](examples/deploy) (운영 미적용) |
| DB 백업·복구 | 서버 측 구성으로 이 공개 자료의 범위 밖 |
| 모니터링 | health/PM2/로그 키워드 → 메신저 알림 스크립트(중복 알림 억제 상태 파일) |
| 개인정보 보존기간 파기 | 1년 보존 대상 테이블 dry-run/실행 스크립트 + 테스트 |

## 예제 실행

```bash
node --test examples/resilient-http/*.test.js examples/ai-cache/*.test.js   # 13 tests
bash examples/deploy/test.sh                                                 # 6 checks (mock pm2/curl)
```

## 공개 범위

고객사의 포트폴리오 공개 동의 범위 안에서, 운영 경험·일반화한 아키텍처·배포 자동화 설계·장애 분석 과정만 공개합니다.

- **포함**: 구성 방식과 그 이유, 배포 흐름의 문제 분석과 개선안, 장애 분석 과정, 운영 환경과 분리해 새로 작성한 예제와 테스트
- **제외**: 고객사명, 도메인, 서버 주소, 실제 화면, 운영 설정 파일, 내부 API·관리자 구조, DB 상세 스키마, 매물·회원·문의 등 고객 데이터, 외부 API 키, 운영 보안 점검 결과

## 상세 문서

| 문서 | 볼 수 있는 내용 |
|---|---|
| [인프라 구성 상세](docs/architecture.md) | 단일 VM 구성, 요청 흐름, 한계 |
| [운영 및 배포 자동화 과정](docs/operations.md) | 현재 배포 흐름과 문제점, 개선안, 모니터링, 점검 모드, 개인정보 보존 |
| [장애 원인 분석 및 해결 사례](docs/troubleshooting.md) | 5건, 근거 수준 표시 |
| [보안 설계](docs/security.md) | 영역별 보안 통제와 정기 점검 방식(점검 결과는 비공개) |
| [테스트 및 검증 결과](docs/validation.md) | 운영 코드 회귀 테스트, 예제 테스트, 미확인 항목 |

## 저작권 및 이용 안내

© 2026 euneun023. 이 저장소의 문서와 예제 코드는 취업용 포트폴리오로 본인이 작성했습니다(AI 코딩 도구 활용).
오픈소스 프로젝트가 아니며 별도 라이선스를 부여하지 않습니다. 채용 검토를 위한 열람과 GitHub 이용약관이 허용하는 범위 외의 복제·수정·배포·상업적 이용은 허락하지 않습니다.
