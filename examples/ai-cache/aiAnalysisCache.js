'use strict';
/**
 * 매물 AI 분석 결과 캐시 (공개용 재작성본, 저장소는 인터페이스로 추상화).
 *
 * 운영 코드에 실제로 있는 것
 *  - 같은 매물을 볼 때마다 LLM을 호출하면 비용·지연이 커짐 → DB에 결과를 TTL(기본 24h, 환경변수로 조정)로 저장
 *  - TTL 이내라도 매물 주소가 바뀌면 캐시를 쓰지 않음
 *  - API 키 미설정·호출 실패·응답 파싱 실패 시 페이지를 깨뜨리지 않고 규칙 기반 기본 분석 문구로 대체
 *
 * 이 공개본에서 일반화·추가한 것 (운영 코드에는 없음)
 *  - 주소 비교 → 분석 입력 전체의 지문(SHA-256) 비교로 일반화
 *  - 실패 시: 이전 결과가 있으면 만료됐더라도 'stale'로 표시, 없으면 'unavailable' 상태 반환
 *    (운영의 "기본 분석 문구 대체" 대신 상태 값을 돌려주는 방식 — 호출 측에서 대체 문구를 고르게 함)
 *  - 동일 매물 동시 요청 시 LLM 호출 1회로 합치기(in-flight 공유)
 */
const crypto = require('node:crypto');

function fingerprint(input) {
  return crypto.createHash('sha256').update(JSON.stringify(input)).digest('hex');
}

function createAiAnalysisCache({ store, analyze, ttlHours = 24, now = () => Date.now(), enabled = true }) {
  const inflight = new Map();

  async function get(listingId, input) {
    if (!enabled) return { status: 'unavailable', reason: 'AI_DISABLED' };
    const fp = fingerprint(input);
    const row = await store.get(listingId);
    if (row && row.fingerprint === fp && now() - row.generatedAt <= ttlHours * 3600_000) {
      return { status: 'ok', cached: true, result: row.result, generatedAt: row.generatedAt };
    }
    if (inflight.has(listingId)) return inflight.get(listingId);

    const p = (async () => {
      try {
        const result = await analyze(input);
        const generatedAt = now();
        await store.set(listingId, { fingerprint: fp, result, generatedAt });
        return { status: 'ok', cached: false, result, generatedAt };
      } catch (err) {
        // 이전 결과가 있으면 만료되었더라도 표시하고, 없으면 분석 불가로 응답
        if (row && row.fingerprint === fp) return { status: 'stale', cached: true, result: row.result, generatedAt: row.generatedAt };
        return { status: 'unavailable', reason: 'AI_ANALYSIS_UNAVAILABLE' };
      } finally {
        inflight.delete(listingId);
      }
    })();
    inflight.set(listingId, p);
    return p;
  }

  return { get };
}

function memoryStore() {
  const m = new Map();
  return { get: async (k) => m.get(k), set: async (k, v) => void m.set(k, v) };
}

module.exports = { createAiAnalysisCache, memoryStore, fingerprint };
