# Validation

| 검증 | 결과 |
|---|---|
| 운영 저장소 단위 테스트(통합·라이브 제외 32개 파일, node:test) | 455 tests: 452 pass, 0 fail, 3 skip — 2026-11-29, 격리 복사본 |
| 공개 예제 `node --test` | 13/13 pass |
| 배포 개선안 Mock 테스트 | 6/6 pass |
| Linux Operations Toolkit 테스트 | 8/8 pass — 컨테이너·GitHub Actions. 포트 정상 0 → 장애 1, 합성 로그 일반·gzip 각 8건·파싱 실패 0 ([상세](linux-operations.md#9-검증-결과)) |
| Linux Operations Toolkit 운영 적용 | **운영 서버에 배포하지 않음**(WSL2·CI·컨테이너에서만 실행) |
| 운영 서버 설정(Nginx, PM2, 방화벽, 백업) | **저장소 밖에 있어 미확인** |
| 부하·성능 수치 | **측정 기록 없음** |
