# Architecture

- **런타임**: Node.js 20, Express 5, EJS 서버 렌더링, `mysql2/promise` 커넥션 풀.
- **배치**: OCI(Oracle Cloud) Compute VM 1대(Ubuntu). Nginx가 TLS를 종료하고 루프백에만 바인딩된 앱으로 프록시.
- **프로세스**: PM2 단일 앱 프로세스. 재부팅 후 기동은 PM2 systemd 유닛(enabled)과 저장된 프로세스 목록에 의존하며, 실제 재부팅으로는 검증하지 않음.
- **데이터**: MySQL 8.0 — 매물, 회원, 문의, 세션, 로그, AI 분석 캐시 등(상세 스키마는 비공개).
- **외부 연동**: 국토교통부 건축물대장, 주소, 지도/GIS API(공공), 지도 SDK, 봇 검증(Turnstile), LLM API.

## 요청 흐름 (매물 상세)

1. Nginx → 앱. 요청 필터링 → 세션 확인.
2. 비로그인: 공개 필드만, 주소 마스킹, 응답 공유 캐시 가능.
   로그인: 전체 필드, `Cache-Control: private, no-store`.
3. AI 분석 영역: 캐시 조회(TTL 24h, 주소가 바뀌면 무효) → 미스 시 LLM 호출 → 실패 시 규칙 기반 기본 분석 문구로 대체(페이지는 정상). 공개 예제는 이를 일반화한 것으로, 차이는 [`examples/ai-cache`](../examples/ai-cache/aiAnalysisCache.js) 상단 주석에 정리.
4. 조회 로그 기록(보존기간 후 파기 대상).

## 한계

- 앱·DB 동거로 DB 부하가 웹 응답에 직접 영향, 수평 확장 불가.
- 일부 서비스가 앱 시작 시 `ALTER TABLE`로 컬럼을 보강하는 런타임 스키마 변경 방식 → 운영 DDL이 배포와 결합됨(마이그레이션 도구로 분리 권장).
