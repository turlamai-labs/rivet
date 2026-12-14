#lang racket/base

(require rackunit
         racket/file
         racket/list
         racket/system
         racket/port
         openssl
         json
         (only-in waybill exn:fail:waybill:transfer? exn:fail:waybill:transfer-reason)
         "../distribution.rkt"
         (submod "../distribution/managed-updater.rkt" test-support)
         (prefix-in pure: "../distribution/crypto-pure.rkt"))

;; Use a fixture key, not publisher credentials. The real HTTPS path uses
;; explicit request-local trust; no machine trust-store changes are needed.
(define cli (find-executable-path "openssl"))
(when cli
  (define root (make-temporary-file "rivet-manifest-tls-~a" 'directory))
  (define owner (make-custodian))
  (dynamic-wind
    void
    (lambda ()
      (define cert (build-path root "server.pem"))
      (define key (build-path root "server.key"))
      (unless (system* cli "req" "-x509" "-newkey" "rsa:2048" "-nodes"
                       "-keyout" key "-out" cert "-subj" "/CN=localhost" "-days" "1")
        (error 'manifest-tls "certificate generation failed"))
      (define private (pure:pure-ed25519-key 'private (make-bytes 32 23)))
      (define public (pure:public-key private))
      (define manifest
        (update-manifest "dev.rivet.test" "1.2.0" 12 'stable
                         "2026-09-28T00:00:00Z" "1.0.0" "1.1.0"
                         #t 100
                         (list (update-artifact 'windows 'x64
                                                "https://updates.example/app.msi"
                                                (make-string 64 #\a) 4 'msi '() #f))))
      (define signed-out (open-output-bytes))
      (write-signed-manifest manifest private "fixture-key" signed-out)
      (define signed (get-output-bytes signed-out))
      (define wrapper (read-json (open-input-bytes signed)))
      (define tampered
        (jsexpr->bytes
         (hash-set wrapper 'payload
                   (bytes->base64-string
                    (bytes-append (base64-string->bytes (hash-ref wrapper 'payload)) #" ")))))
      (define ctx (ssl-make-server-context 'auto))
      (ssl-load-certificate-chain! ctx cert)
      (ssl-load-private-key! ctx key)
      (define listener
        (parameterize ([current-custodian owner])
          (ssl-listen 0 4 #t "127.0.0.1" ctx)))
      (define-values (_host port _remote-host _remote-port) (ssl-addresses listener #t))
      (define requests (make-hash))
      (define (respond out body)
        (fprintf out "HTTP/1.1 200 OK\r\nContent-Length: ~a\r\nConnection: close\r\n\r\n"
                 (bytes-length body))
        (write-bytes body out))
      (parameterize ([current-custodian owner])
        (thread
         (lambda ()
           (let loop ()
             (with-handlers ([exn:fail? void])
               (define-values (in out) (ssl-accept listener))
               (dynamic-wind
                 void
                 (lambda ()
                   (define request (read-bytes-line in 'any))
                   (let read-headers ()
                     (define line (read-bytes-line in 'any))
                     (unless (or (eof-object? line) (equal? line #"")) (read-headers)))
                   (define match (and (bytes? request) (regexp-match #rx#"^GET ([^ ]+) " request)))
                   (define route (if match (cadr match) #"unknown"))
                   (hash-update! requests route add1 0)
                   (cond
                     [(equal? route #"/retry")
                      (if (= (hash-ref requests route) 1)
                          (write-bytes #"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)
                          (respond out signed))]
                     [(equal? route #"/tampered") (respond out tampered)]
                     [(equal? route #"/downgrade")
                      (write-bytes #"HTTP/1.1 302 Found\r\nLocation: http://localhost/manifest\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                     [(equal? route #"/missing")
                      (write-bytes #"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                     [(equal? route #"/artifact") (respond out #"test")]
                     [(equal? route #"/short") (respond out #"bad")]
                     [(equal? route #"/long") (respond out #"test!")]
                     [(equal? route #"/digest") (respond out #"fail")]
                     [(equal? route #"/html")
                      (write-bytes #"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 4\r\nConnection: close\r\n\r\nhtml" out)]
                     [(equal? route #"/duplicate")
                      (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nContent-Length: 4\r\nConnection: close\r\n\r\ntest" out)]
                     [(equal? route #"/sidecar-chunked")
                      (write-bytes #"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n4\r\ntest\r\n0\r\n\r\n" out)]
                     [(equal? route #"/sidecar-redirect")
                      (write-bytes #"HTTP/1.1 302 Found\r\nContent-Type: text/html\r\nLocation: /artifact\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                     [(equal? route #"/sidecar-loop")
                      (write-bytes #"HTTP/1.1 302 Found\r\nLocation: /sidecar-loop\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                     [(equal? route #"/sidecar-truncated")
                      (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nte" out)]
                     [(equal? route #"/sidecar-204")
                      (write-bytes #"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n" out)]
                     [(equal? route #"/artifact-503")
                      (write-bytes #"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                     [else (respond out signed)])
                   (flush-output out))
                 (lambda () (close-output-port out) (close-input-port in))))
             (loop)))))
      (define (fetch route #:maximum [maximum 65536] #:key-id [key-id "fixture-key"])
        (fetch-update-manifest (format "https://localhost:~a~a" port route) public
                               #:key-id key-id #:maximum-bytes maximum
                               #:connect-timeout-seconds 5 #:idle-timeout-seconds 5
                               #:trusted-ca-file cert))
      (define ((transfer-reason reason) e)
        (and (exn:fail:waybill:transfer? e)
             (eq? (exn:fail:waybill:transfer-reason e) reason)))
      (check-equal? (update-manifest-version (fetch "/retry")) "1.2.0")
      (check-equal? (hash-ref requests #"/retry") 2)
      (check-exn #rx"signature verification failed" (lambda () (fetch "/tampered")))
      (check-equal? (hash-ref requests #"/tampered") 1)
      (check-exn #rx"unexpected key" (lambda () (fetch "/wrong-key" #:key-id "other")))
      (check-equal? (hash-ref requests #"/wrong-key") 1)
      (check-exn (transfer-reason 'url-policy) (lambda () (fetch "/downgrade")))
      (check-equal? (hash-ref requests #"/downgrade") 1)
      (check-exn (transfer-reason 'http-status) (lambda () (fetch "/missing")))
      (check-equal? (hash-ref requests #"/missing") 1)
      (check-exn (transfer-reason 'byte-limit) (lambda () (fetch "/limited" #:maximum 1)))
      (check-equal? (hash-ref requests #"/limited") 1)

      ;; Exercise the real public selected-artifact adapter through TLS.
      ;; Preserve the prior destination and leave no staging directory on
      ;; every failure, including caller break while a progress callback runs.
      (define payload-file (build-path root "expected.bin"))
      (display-to-file "test" payload-file)
      (define digest (sha256-file/hex payload-file))
      (define dest (build-path root "download.bin"))
      (define config
        (updater-config "dev.rivet.test" "1.1.0" 'stable 'windows 'x64
                        public "fixture-key" 0 1024 #f))
      (define (candidate-for route)
        (define artifact
          (struct-copy update-artifact (car (update-manifest-artifacts manifest))
                       [url (format "https://localhost:~a~a" port route)]
                       [sha256 digest]))
        (update-candidate (struct-copy update-manifest manifest [artifacts (list artifact)])
                          artifact))
      (define (download config candidate destination
                        #:on-progress [progress void]
                        #:progress-every [every #f]
                        #:total [total #f])
        (download-update config candidate destination
                         #:on-progress progress #:progress-every every
                         #:connect-timeout-seconds 5
                         #:stall-timeout-seconds 5
                         #:total-timeout-seconds total
                         #:trusted-ca-file cert))
      (define (exercise route failure #:hook [hook void] #:total [total #f])
        (display-to-file "previous" dest #:exists 'replace)
        (define before (directory-list root))
        (define reports '())
        (define candidate (candidate-for route))
        (define (run)
          (download config candidate dest
                    #:progress-every 2 #:total total
                    #:on-progress (lambda (n) (set! reports (cons n reports)) (hook n))))
        (cond
          [failure
           (check-exn failure run)
           (check-equal? (file->bytes dest) #"previous")]
          [else
           (check-equal? (run) dest)
           (check-equal? (file->bytes dest) #"test")
           (check-equal? (verify-update-artifact! candidate dest) dest)
           (check-equal? (car reports) 4)
           (check-equal? (last reports) 0)])
        (check-equal? (directory-list root) before))
      (exercise "/artifact" #f)
      (exercise "/short" #rx"size does not match"
                #:hook (lambda (_) (error 'probe "unexpected progress")))
      (exercise "/long" #rx"permitted byte limit"
                #:hook (lambda (_) (error 'probe "unexpected progress")))
      (exercise "/digest" #rx"SHA-256 does not match")
      (exercise "/html" #rx"SHA-256 does not match")
      (exercise "/duplicate" (transfer-reason 'response-framing))
      (exercise "/downgrade" (transfer-reason 'url-policy))
      (exercise "/artifact-503" (transfer-reason 'http-status)
                #:hook (lambda (_) (error 'probe "unexpected progress")))
      (define callback-failure
        (exn:fail "caller callback failed" (current-continuation-marks)))
      (exercise "/artifact" (lambda (e) (eq? e callback-failure))
                #:hook (lambda (n) (when (positive? n) (raise callback-failure)))
                #:total 10)

      ;; Public sidecar adapter replaces the legacy private HTTP tests.
      (define (sibling route #:sha [sha digest] #:limit [limit 4]
                       #:progress [progress void] #:ca [ca cert])
        (fetch-sibling-asset (format "https://localhost:~a~a" port route) dest
                             #:sha256 sha #:maximum-bytes limit
                             #:on-progress progress #:trusted-ca-file ca
                             #:connect-timeout-seconds 5 #:idle-timeout-seconds 5))
      (for ([route (in-list '("/artifact" "/sidecar-chunked" "/sidecar-redirect"))])
        (define reports '())
        (check-equal? (sibling route #:progress (lambda (n) (set! reports (cons n reports)))) dest)
        (check-equal? (file->bytes dest) #"test")
        (check-equal? (last reports) 0)
        (check-equal? (car reports) 4))
      (check-equal? (sibling "/artifact" #:sha #f) dest)
      (display-to-file "previous" dest #:exists 'replace)
      (define sidecar-before (directory-list root))
      (define (no-progress _) (error 'probe "unexpected body progress"))
      (for ([route (in-list '("/html" "/artifact-503" "/missing" "/sidecar-204"
                              "/duplicate" "/downgrade" "/sidecar-loop" "/long"))]
            [failure (in-list (list #rx"HTML error page"
                                    (transfer-reason 'http-status) (transfer-reason 'http-status)
                                    (transfer-reason 'http-status) (transfer-reason 'response-framing)
                                    (transfer-reason 'url-policy) (transfer-reason 'redirect-limit)
                                    (transfer-reason 'byte-limit)))])
        (check-exn failure (lambda () (sibling route #:sha #f #:progress no-progress)))
        (check-equal? (file->bytes dest) #"previous")
        (check-equal? (directory-list root) sidecar-before))
      (check-exn (transfer-reason 'response-length-mismatch)
                 (lambda () (sibling "/sidecar-truncated" #:sha #f)))
      (check-exn #rx"SHA-256 does not match" (lambda () (sibling "/digest")))
      (check-exn (lambda (e) (eq? e callback-failure))
                 (lambda () (sibling "/artifact" #:progress (lambda (_) (raise callback-failure)))))
      (check-equal? (file->bytes dest) #"previous")
      (check-equal? (directory-list root) sidecar-before)
      (define entered (make-semaphore 0))
      (define stopped (make-channel))
      (define sidecar-caller
        (thread
         (lambda ()
           (with-handlers ([exn:break? (lambda (_) (channel-put stopped 'cancelled))])
             (sibling "/artifact" #:progress
                      (lambda (n)
                        (when (positive? n)
                          (semaphore-post entered)
                          (sync never-evt))))))))
      (dynamic-wind
        void
        (lambda ()
          (check-not-false (sync/timeout 5 entered))
          (break-thread sidecar-caller)
          (check-equal? (sync/timeout 5 stopped) 'cancelled)
          (check-not-false (sync/timeout 5 (thread-dead-evt sidecar-caller)))
          (check-equal? (file->bytes dest) #"previous")
          (check-equal? (directory-list root) sidecar-before))
        (lambda () (kill-thread sidecar-caller)))

      ;; Managed updater uses break-thread on the caller, while Waybill
      ;; owns the network worker. Block that worker inside a real progress
      ;; callback, then verify cancellation removes the staging directory.
      (display-to-file "previous" dest #:exists 'replace)
      (define before-cancel (directory-list root))
      (define callback-entered (make-semaphore 0))
      (define callback-worker (box #f))
      (define selected (candidate-for "/artifact"))
      (define (fixture-fetch _url _public
                             #:key-id [_id #f] #:trusted-keys [_keys #f]
                             #:maximum-bytes [_maximum 65536])
        (update-candidate-manifest selected))
      (define (managed-download cfg candidate destination
                                #:on-progress progress #:progress-every every)
        (download cfg candidate destination
                  #:progress-every every
                  #:on-progress
                  (lambda (n)
                    (progress n)
                    (when (positive? n)
                      (set-box! callback-worker (current-thread))
                      (semaphore-post callback-entered)
                      (sync never-evt)))))
      (define managed
        (parameterize ([current-managed-fetch-manifest fixture-fetch]
                       [current-managed-download managed-download])
          (make-updater #:application-id "dev.rivet.test"
                        #:current-version "1.1.0"
                        #:platform 'windows #:architecture 'x64
                        #:public-key public #:key-id "fixture-key"
                        #:manifest-url (format "https://localhost:~a/manifest" port)
                        #:data-directory root
                        #:destination (lambda (_) dest)
                        #:rollout-bucket 0
                        #:stall-timeout 10 #:total-timeout 20)))
      (check-equal? (hash-ref (updater-check! managed) 'status) "available")
      (updater-download! managed)
      (check-not-false (sync/timeout 5 callback-entered))
      (check-true (updater-cancel! managed))
      (define cancelled (updater-wait managed 10))
      (check-not-false cancelled)
      (check-equal? (hash-ref cancelled 'phase) "cancelled")
      (check-not-false (sync/timeout 5 (thread-dead-evt (unbox callback-worker))))
      (check-equal? (file->bytes dest) #"previous")
      (check-equal? (directory-list root) before-cancel))
    (lambda ()
      (custodian-shutdown-all owner)
      (delete-directory/files root))))
