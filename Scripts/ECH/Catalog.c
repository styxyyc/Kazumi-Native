#include "KazumiECH.h"
#include <Security/Security.h>
#include <curl/curl.h>
#include <openssl/ssl.h>
#include <openssl/pool.h>
#include <pthread.h>
#include <string.h>
#include <stdlib.h>

typedef struct {
    KZResponse response;
    const char *host;
    KZCancelled cancelled;
    void *context;
} Transfer;

static pthread_once_t once = PTHREAD_ONCE_INIT;
static CURLcode initialized = CURLE_FAILED_INIT;
static void initialize(void) { initialized = curl_global_init(CURL_GLOBAL_DEFAULT); }

// Refuse ECH rejection and GREASE before sending any application bytes.
// Verify the original DNS name and chain with Apple's SSL trust policy.
static enum ssl_verify_result_t verify(SSL *ssl, uint8_t *alert) {
    Transfer *t = SSL_CTX_get_app_data(SSL_get_SSL_CTX(ssl));
    if (!t || !SSL_ech_accepted(ssl)) return ssl_verify_invalid;
    t->response.trust_error = 1;
    const STACK_OF(CRYPTO_BUFFER) *chain = SSL_get0_peer_certificates(ssl);
    if (!chain || !sk_CRYPTO_BUFFER_num(chain)) return ssl_verify_invalid;
    CFMutableArrayRef certs = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    if (!certs) return ssl_verify_invalid;
    for (size_t i = 0; i < sk_CRYPTO_BUFFER_num(chain); ++i) {
        const CRYPTO_BUFFER *der = sk_CRYPTO_BUFFER_value(chain, i);
        CFDataRef bytes = CFDataCreate(NULL, CRYPTO_BUFFER_data(der), CRYPTO_BUFFER_len(der));
        if (!bytes) { CFRelease(certs); return ssl_verify_invalid; }
        SecCertificateRef cert = SecCertificateCreateWithData(NULL, bytes);
        CFRelease(bytes);
        if (!cert) { CFRelease(certs); return ssl_verify_invalid; }
        CFArrayAppendValue(certs, cert);
        CFRelease(cert);
    }
    CFStringRef name = CFStringCreateWithCString(NULL, t->host, kCFStringEncodingASCII);
    if (!name) { CFRelease(certs); return ssl_verify_invalid; }
    SecPolicyRef policy = SecPolicyCreateSSL(true, name);
    if (!policy) { CFRelease(name); CFRelease(certs); return ssl_verify_invalid; }
    SecTrustRef trust = NULL;
    bool ok = SecTrustCreateWithCertificates(certs, policy, &trust) == errSecSuccess &&
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess &&
              SecTrustEvaluateWithError(trust, NULL);
    if (trust) CFRelease(trust);
    CFRelease(policy);
    CFRelease(name);
    CFRelease(certs);
    t->response.trust_error = !ok;
    t->response.verified = ok;
    return ok ? ssl_verify_ok : ssl_verify_invalid;
}

static CURLcode configure(CURL *curl, void *ctx, void *data) {
    if (!SSL_CTX_set_app_data((SSL_CTX *)ctx, data)) return CURLE_SSL_CONNECT_ERROR;
    SSL_CTX_set_custom_verify(ctx, SSL_VERIFY_PEER, verify);
    return CURLE_OK;
}

static int progress(void *data, curl_off_t dt, curl_off_t dn, curl_off_t ut, curl_off_t un) {
    Transfer *t = data;
    return t->cancelled(t->context);
}

static size_t receive(char *bytes, size_t size, size_t count, void *data) {
    KZResponse *r = data;
    if (!r->verified || size != 1) return 0;
    if (count > 8 * 1024 * 1024 - r->count) { r->overflow = 1; return 0; }
    uint8_t *next = realloc(r->bytes, r->count + count);
    if (!next) return 0;
    r->bytes = next;
    memcpy(next + r->count, bytes, count);
    r->count += count;
    return count;
}

#define SET(key, value) do { if (curl_easy_setopt(handle, CURLOPT_##key, value) != CURLE_OK) goto done; } while (0)

KZResponse kz_catalog_ech(const char *url, const char *agent, const char *config,
                          const uint8_t *body, size_t length, long milliseconds,
                          KZCancelled cancelled, void *context) {
    Transfer t = { .cancelled = cancelled, .context = context };
    if (milliseconds <= 0 || cancelled(context)) return t.response;
    if (!strncmp(url, "https://api.bgm.tv/", 19)) t.host = "api.bgm.tv";
    else if (!strncmp(url, "https://next.bgm.tv/", 20)) t.host = "next.bgm.tv";
    else if (!strncmp(url, "https://lain.bgm.tv/", 20)) t.host = "lain.bgm.tv";
    else return t.response;
    pthread_once(&once, initialize);
    if (initialized != CURLE_OK) return t.response;
    CURL *handle = curl_easy_init();
    if (!handle) return t.response;
    char record[128];
    snprintf(record, sizeof(record), "%s:443:172.67.134.140,104.21.6.61,172.67.73.67", t.host);
    struct curl_slist *addresses = curl_slist_append(NULL, record);
    struct curl_slist *headers = curl_slist_append(NULL, body ? "Content-Type: application/json" : "Accept: */*");
    if (!addresses || !headers) goto done;
    SET(URL, url);
    SET(USERAGENT, agent);
    SET(PROXY, "");
    SET(RESOLVE, addresses);
    SET(NOSIGNAL, 1L);
    SET(TIMEOUT_MS, milliseconds);
    SET(SSL_CTX_FUNCTION, configure);
    SET(SSL_CTX_DATA, &t);
    SET(ECH, "hard");
    SET(ECH, config);
    SET(HTTPHEADER, headers);
    SET(ACCEPT_ENCODING, "gzip");
    SET(WRITEFUNCTION, receive);
    SET(WRITEDATA, &t.response);
    SET(XFERINFOFUNCTION, progress);
    SET(XFERINFODATA, &t);
    SET(NOPROGRESS, 0L);
    if (body) {
        SET(POSTFIELDSIZE_LARGE, (curl_off_t)length);
        SET(POSTFIELDS, body);
    }
    if (curl_easy_perform(handle) == CURLE_OK && t.response.verified)
        curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &t.response.status);
done:
    curl_easy_cleanup(handle);
    curl_slist_free_all(addresses);
    curl_slist_free_all(headers);
    return t.response;
}
