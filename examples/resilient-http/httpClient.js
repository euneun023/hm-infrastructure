'use strict';
/**
 * 외부 공공 API 호출용 HTTP 클라이언트 (공개용 재작성본).
 *
 * 운영 코드에 있는 대응 (공개용으로 다시 작성)
 *  - 공공데이터 API 도메인에만 IPv4 우선 DNS 조회 적용(도입 당시 원인 기록은 남아 있지 않음)
 *  - 일시적 5xx/429·네트워크 오류만 300/900/1800ms + 지터로 재시도, 영구 4xx는 즉시 실패
 *    (영구 오류를 재시도하면 쿼터만 소모)
 * 운영 코드와 다른 점: 요청 함수를 주입받는 형태로 단순화해 네트워크 없이 테스트할 수 있게 함
 */
const dns = require('node:dns');
const net = require('node:net');

const RETRYABLE_NETWORK = new Set(['ECONNABORTED', 'ETIMEDOUT', 'ECONNRESET', 'EAI_AGAIN', 'UND_ERR_CONNECT_TIMEOUT']);
const RETRYABLE_STATUS = new Set([408, 429, 500, 502, 503, 504]);

function ipv4FirstLookup(hostname, options, callback) {
  const base = { ...(typeof options === 'number' ? { family: options } : options || {}), all: false };
  dns.lookup(hostname, { ...base, family: 4 }, (err, address, family) => {
    if (!err && net.isIP(address)) return callback(null, address, family || 4);
    dns.lookup(hostname, base, (err2, address2, family2) => {
      if (!err2 && net.isIP(address2)) return callback(null, address2, family2 || 0);
      return callback(err2 || err || new Error('DNS_LOOKUP_FAILED'));
    });
  });
}

function isRetryableError(err) {
  return Boolean(err && (RETRYABLE_NETWORK.has(err.code) || RETRYABLE_NETWORK.has(err.cause?.code) || err.name === 'AbortError'));
}

/**
 * @param {() => Promise<{status:number, data:any}>} send  실제 요청 함수(테스트에서 주입)
 * @param {{maxRetries?:number, backoffsMs?:number[], sleep?:(ms:number)=>Promise<void>, random?:()=>number, log?:(m:string)=>void}} opts
 */
async function requestWithRetry(send, opts = {}) {
  const maxRetries = opts.maxRetries ?? 3;
  const backoffs = opts.backoffsMs ?? [300, 900, 1800];
  const sleep = opts.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms)));
  const random = opts.random ?? Math.random;
  const log = opts.log ?? (() => {});

  let lastError;
  for (let attempt = 1; attempt <= maxRetries + 1; attempt++) {
    try {
      const res = await send();
      if (res.status >= 200 && res.status < 300) return { ...res, attempts: attempt };
      if (!RETRYABLE_STATUS.has(res.status)) {
        const e = new Error(`non-retryable status ${res.status}`);
        e.status = res.status;
        e.attempts = attempt;
        throw e;
      }
      lastError = Object.assign(new Error(`retryable status ${res.status}`), { status: res.status });
    } catch (err) {
      if (err.status && !RETRYABLE_STATUS.has(err.status)) throw err;
      if (!err.status && !isRetryableError(err)) throw err;
      lastError = err;
    }
    if (attempt > maxRetries) break;
    const wait = (backoffs[attempt - 1] ?? backoffs[backoffs.length - 1]) + Math.floor(random() * 201);
    log(`retry ${attempt}/${maxRetries} in ${wait}ms (${lastError.status || lastError.code || lastError.message})`);
    await sleep(wait);
  }
  lastError.attempts = maxRetries + 1;
  throw lastError;
}

module.exports = { ipv4FirstLookup, isRetryableError, requestWithRetry, RETRYABLE_STATUS };
