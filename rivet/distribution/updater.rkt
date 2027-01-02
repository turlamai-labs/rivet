#lang racket/base

(require json
         racket/file
         racket/path
         (only-in waybill verify-artifact! download-artifact!
                  fetch-https-bytes fetch-https-file! call-with-transfer-retry
                  exn:fail:waybill:transfer? exn:fail:waybill:transfer-reason)
         "crypto.rkt"
         "manifest.rkt"
         "version.rkt")

(provide (struct-out updater-config)
         (struct-out update-candidate)
         (struct-out install-plan)
         fetch-update-manifest
         fetch-sibling-asset
         select-update
         download-update
         verify-update-artifact!
         make-install-plan
         execute-install-plan!
         recover-install-plan!)

(struct updater-config
  (application-id current-version channel platform architecture
                  public-key expected-key-id rollout-bucket maximum-download-bytes
                  component)
  #:transparent)

(struct update-candidate (manifest artifact) #:transparent)
(struct install-plan (candidate downloaded-path backup-path install restart rollback) #:transparent)

(define install-journal-schema 1)
(define install-journal-phases
  '(prepared installing installed restarting restarted checking healthy
             committing committed rollback-started rolled-back rollback-failed))

(define update-fetch-connect-timeout-seconds 30)
(define update-fetch-idle-timeout-seconds 60)

(define (fetch-update-manifest manifest-url public-key
                               #:key-id [key-id #f]
                               #:trusted-keys [trusted-keys #f]
                               #:maximum-bytes [maximum-bytes (* 1024 1024)]
                               #:connect-timeout-seconds
                               [connect-timeout-seconds
                                update-fetch-connect-timeout-seconds]
                               #:idle-timeout-seconds
                               [idle-timeout-seconds
                                update-fetch-idle-timeout-seconds]
                               #:trusted-ca-file [trusted-ca-file #f])
  (unless (and (string? manifest-url)
               (regexp-match? #px"^https://" manifest-url))
    (raise-argument-error 'fetch-update-manifest "HTTPS URL string" manifest-url))
  (unless (exact-positive-integer? maximum-bytes)
    (raise-argument-error 'fetch-update-manifest "exact-positive-integer?" maximum-bytes))
  (for ([seconds (in-list (list connect-timeout-seconds idle-timeout-seconds))])
    (unless (and (real? seconds) (positive? seconds) (< seconds +inf.0))
      (raise-argument-error 'fetch-update-manifest "finite-positive-real?" seconds)))
  (define total (+ connect-timeout-seconds idle-timeout-seconds))
  (unless (< total +inf.0)
    (raise-arguments-error 'fetch-update-manifest "combined deadline must be finite"))
  ;; Waybill enforces HTTPS at every hop, hostname/certificate verification,
  ;; byte/framing limits and bounded worker cleanup. Retry only classified
  ;; transient transfer failures, never invalid signatures or feed contents.
  (define payload
    (call-with-transfer-retry
     (lambda ()
       (fetch-https-bytes manifest-url
                          #:maximum-bytes maximum-bytes
                          #:connect-timeout-seconds connect-timeout-seconds
                          #:stall-timeout-seconds idle-timeout-seconds
                          #:total-timeout-seconds total
                          #:trusted-ca-file trusted-ca-file))
     #:maximum-attempts 3
     #:initial-delay-seconds 0.5
     #:maximum-delay-seconds 2))
  (verify-signed-manifest (open-input-bytes payload)
                          public-key
                          #:key-id key-id
                          #:trusted-keys trusted-keys))

;; Sidecars are not authenticated merely because TLS succeeds. Preserve the
;; caller-owned HTML error policy while Waybill owns the bounded transport.
(define (fetch-sibling-asset url destination
                             #:sha256 [expected-sha256 #f]
                             #:maximum-bytes [maximum-bytes (* 1024 1024 1024)]
                             #:on-progress [on-progress void]
                             #:connect-timeout-seconds
                             [connect-timeout-seconds
                              update-fetch-connect-timeout-seconds]
                             #:idle-timeout-seconds
                             [idle-timeout-seconds
                              update-fetch-idle-timeout-seconds]
                             #:trusted-ca-file [trusted-ca-file #f])
  (unless (and (string? url) (regexp-match? #px"^https://" url))
    (raise-argument-error 'fetch-sibling-asset "HTTPS URL string" url))
  (unless (exact-positive-integer? maximum-bytes)
    (raise-argument-error 'fetch-sibling-asset "exact-positive-integer?" maximum-bytes))
  (for ([seconds (in-list (list connect-timeout-seconds idle-timeout-seconds))])
    (unless (and (real? seconds) (positive? seconds) (< seconds +inf.0))
      (raise-argument-error 'fetch-sibling-asset "finite-positive-real?" seconds)))
  (define total (+ connect-timeout-seconds idle-timeout-seconds))
  (unless (< total +inf.0)
    (raise-arguments-error 'fetch-sibling-asset "combined deadline must be finite"))
  (with-handlers ([exn:fail:waybill:transfer?
                   (lambda (e)
                     (if (eq? (exn:fail:waybill:transfer-reason e) 'digest-mismatch)
                         (error 'fetch-sibling-asset "sibling asset SHA-256 does not match the expected value")
                         (raise e)))])
    (fetch-https-file! url destination
                       #:maximum-bytes maximum-bytes #:sha256 expected-sha256
                       #:validate-headers
                       (lambda (headers)
                         (when (ormap (lambda (h)
                                        (regexp-match? #rx#"^(?i:content-type):[ \t]*(?i:text/html)" h))
                                      headers)
                           (error 'fetch-sibling-asset "request returned an HTML error page")))
                       #:on-progress on-progress #:progress-every 1
                       #:connect-timeout-seconds connect-timeout-seconds
                       #:stall-timeout-seconds idle-timeout-seconds
                       #:total-timeout-seconds total
                       #:trusted-ca-file trusted-ca-file)))

;; `portable` is the policy class for any self-replacing tree, so it covers
;; both the portable ZIP and the Linux tar.gz feed shape a product may ship.
;; `targz` names that archive shape explicitly: an unpacked zip and an
;; unpacked tar.gz are the same directory tree to `current-install-kind`, so
;; only the product can say which payload its feed should prefer/force.
(define install-kinds '(portable targz msi appimage package-manager))

(define (artifact-matches-install-kind? artifact install-kind)
  (or (not install-kind)
      (case install-kind
        [(portable) (memq (update-artifact-installer artifact) '(zip targz))]
        [(targz) (eq? (update-artifact-installer artifact) 'targz)]
        [(msi) (eq? (update-artifact-installer artifact) 'msi)]
        [(appimage) (eq? (update-artifact-installer artifact) 'appimage)]
        [(package-manager)
         (and (memq (update-artifact-installer artifact) '(deb rpm)) #t)])))

(define (select-update config manifest #:install-kind [install-kind #f])
  (unless (or (not install-kind) (memq install-kind install-kinds))
    (raise-argument-error 'select-update
                          "(or/c #f 'portable 'targz 'msi 'appimage 'package-manager)"
                          install-kind))
  (cond
    [(not (string=? (updater-config-application-id config)
                    (update-manifest-application-id manifest)))
     (error 'select-update "update manifest application identity mismatch")]
    [(not (eq? (updater-config-channel config)
               (update-manifest-channel manifest))) #f]
    [(not (version>? (update-manifest-version manifest)
                     (updater-config-current-version config))) #f]
    [(version<? (updater-config-current-version config)
                (update-manifest-minimum-version manifest)) #f]
    [(>= (updater-config-rollout-bucket config)
         (update-manifest-rollout manifest)) #f]
    [else
     (define component (updater-config-component config))
     (define artifact
       (for/first ([item (in-list (update-manifest-artifacts manifest))]
                   #:when (and (eq? (update-artifact-platform item)
                                    (updater-config-platform config))
                               (eq? (update-artifact-architecture item)
                                    (updater-config-architecture config))
                               (eq? (update-artifact-component item) component)
                               (artifact-matches-install-kind? item install-kind)))
         item))
     (and artifact (update-candidate manifest artifact))]))

;; Translate the shared integrity failures at Rivet's public boundary.
;; Existing-file diagnostics retain the expected/actual fields; a streamed
;; failure has no published file to inspect. Do not catch TLS, filesystem,
;; callback or cancellation exceptions as integrity failures.
(define (with-artifact-integrity-errors artifact thunk [path #f])
  (with-handlers
      ([exn:fail:waybill:transfer?
        (lambda (e)
          (case (exn:fail:waybill:transfer-reason e)
            [(size-mismatch)
             (if path
                 (raise-arguments-error 'verify-update-artifact!
                                        "download size does not match signed manifest"
                                        "expected" (update-artifact-size artifact)
                                        "actual" (file-size path))
                 (raise-arguments-error 'verify-update-artifact!
                                        "download size does not match signed manifest"
                                        "expected" (update-artifact-size artifact)))]
            [(digest-mismatch)
             (if path
                 (raise-arguments-error 'verify-update-artifact!
                                        "download SHA-256 does not match signed manifest"
                                        "expected" (update-artifact-sha256 artifact)
                                        "actual" (string-downcase (sha256-file/hex path)))
                 (raise-arguments-error 'verify-update-artifact!
                                        "download SHA-256 does not match signed manifest"
                                        "expected" (update-artifact-sha256 artifact)))]
            [(byte-limit)
             (error 'download-update "response exceeds permitted byte limit")]
            [else (raise e)]))])
    (thunk)))

(define (verify-update-artifact! candidate path)
  (define artifact (update-candidate-artifact candidate))
  (with-artifact-integrity-errors
   artifact
   (lambda ()
     (verify-artifact! path (update-artifact-size artifact)
                       (update-artifact-sha256 artifact)))
   path))

(define (download-update config candidate destination
                         #:on-progress [on-progress void]
                         #:progress-every [configured-progress-every #f]
                         #:stall-timeout-seconds [stall-timeout-seconds 60]
                         #:total-timeout-seconds [total-timeout-seconds #f]
                         #:connect-timeout-seconds [connect-timeout-seconds 30]
                         #:trusted-ca-file [trusted-ca-file #f])
  (unless (and (procedure? on-progress)
               (procedure-arity-includes? on-progress 1))
    (raise-argument-error 'download-update
                          "procedure accepting one argument"
                          on-progress))
  (unless (and (real? stall-timeout-seconds) (> stall-timeout-seconds 0))
    (raise-argument-error 'download-update
                          "positive real?"
                          stall-timeout-seconds))
  (unless (or (not total-timeout-seconds)
              (and (real? total-timeout-seconds) (> total-timeout-seconds 0)))
    (raise-argument-error 'download-update
                          "(or/c #f positive real?)"
                          total-timeout-seconds))
  (unless (or (not configured-progress-every)
              (exact-positive-integer? configured-progress-every))
    (raise-argument-error 'download-update
                          "(or/c #f exact-positive-integer?)"
                          configured-progress-every))
  (define artifact (update-candidate-artifact candidate))
  (define maximum (updater-config-maximum-download-bytes config))
  (when (> (update-artifact-size artifact) maximum)
    (error 'download-update "signed artifact size exceeds configured download limit"))
  ;; Authenticated manifest size and SHA-256 remain the source of truth.
  ;; Waybill owns HTTPS, response framing, worker cleanup and publication.
  (define url (update-artifact-url artifact))
  (unless (and (string? url) (regexp-match? #px"^https://" url))
    (raise-argument-error 'download-update "HTTPS artifact URL string" url))
  (with-artifact-integrity-errors
   artifact
   (lambda ()
     (download-artifact! url destination
                         #:size (update-artifact-size artifact)
                         #:sha256 (update-artifact-sha256 artifact)
                         ;; The caller ceiling was checked above.
                         #:maximum-bytes (update-artifact-size artifact)
                         #:on-progress on-progress
                         #:progress-every configured-progress-every
                         #:connect-timeout-seconds connect-timeout-seconds
                         #:stall-timeout-seconds stall-timeout-seconds
                         #:total-timeout-seconds total-timeout-seconds
                         #:trusted-ca-file trusted-ca-file))))

(define (make-install-plan candidate downloaded-path
                           #:backup-path [backup-path #f]
                           #:install install
                           #:restart [restart void]
                           #:rollback [rollback void])
  (install-plan candidate downloaded-path backup-path install restart rollback))

(define (normalized-path-string path)
  (path->string (simplify-path (path->complete-path path) #f)))

(define (install-journal-record plan phase)
  (define candidate (install-plan-candidate plan))
  (define manifest (update-candidate-manifest candidate))
  (define artifact (update-candidate-artifact candidate))
  (hasheq 'schema install-journal-schema
          'application_id (update-manifest-application-id manifest)
          'version (update-manifest-version manifest)
          'artifact_sha256 (update-artifact-sha256 artifact)
          'downloaded_path
          (normalized-path-string (install-plan-downloaded-path plan))
          'backup_path
          (and (install-plan-backup-path plan)
               (normalized-path-string (install-plan-backup-path plan)))
          'phase (symbol->string phase)))

(define (write-install-journal! path record)
  (make-parent-directory* path)
  (define temporary (path-add-extension path #".partial"))
  (when (file-exists? temporary) (delete-file temporary))
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (when (file-exists? temporary) (delete-file temporary))
                     (raise e))])
    (call-with-output-file temporary
      #:exists 'truncate/replace
      (lambda (out)
        (write-json record out)
        (newline out)
        (flush-output out)))
    (rename-file-or-directory temporary path #t)))

(define (read-install-journal path)
  (unless (file-exists? path)
    (raise-arguments-error 'recover-install-plan!
                           "install transaction journal does not exist"
                           "journal" path))
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (raise-arguments-error
                      'recover-install-plan!
                      "install transaction journal is malformed"
                      "journal" path
                      "detail" (exn-message e)))])
    (call-with-input-file path read-json)))

(define (journal-phase record)
  (define value (and (hash? record) (hash-ref record 'phase #f)))
  (define phase (and (string? value) (string->symbol value)))
  (and (memq phase install-journal-phases) phase))

(define (journal-matches-plan? record plan)
  (and (hash? record)
       (equal? (hash-ref record 'schema #f) install-journal-schema)
       (equal? record
               (install-journal-record plan (journal-phase record)))))

(define (delete-install-journal! path)
  (when (file-exists? path) (delete-file path)))

(define (record-install-phase! plan journal-path phase)
  (when journal-path
    (write-install-journal! journal-path
                            (install-journal-record plan phase))))

(define (rollback-allowed? plan)
  (update-manifest-rollback-allowed?
   (update-candidate-manifest (install-plan-candidate plan))))

(define (rollback-after-failure! plan journal-path original-error)
  (when (rollback-allowed? plan)
    (record-install-phase! plan journal-path 'rollback-started)
    (with-handlers
        ([exn:fail?
          (lambda (rollback-error)
            (record-install-phase! plan journal-path 'rollback-failed)
            (raise
             (exn:fail
              (format "~a; rollback also failed: ~a"
                      (exn-message original-error)
                      (exn-message rollback-error))
              (exn-continuation-marks original-error))))])
      ((install-plan-rollback plan)))
    (record-install-phase! plan journal-path 'rolled-back)
    (when journal-path (delete-install-journal! journal-path)))
  (raise original-error))

(define (execute-install-plan! plan
                               #:health-check [health-check (lambda () #t)]
                               #:commit [commit void]
                               #:journal-path [journal-path #f])
  ;; Platform adapters own elevation and process replacement. Rivet controls
  ;; the verified input, durable phase journal, health gate, and failure path,
  ;; keeping this state machine out of RVT1 and away from the embedded runtime
  ;; transport. A restart callback must return after starting the replacement;
  ;; the health check decides when that replacement is ready to commit.
  (record-install-phase! plan journal-path 'prepared)
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (rollback-after-failure! plan journal-path e))])
    (record-install-phase! plan journal-path 'installing)
    ((install-plan-install plan) (install-plan-downloaded-path plan))
    (record-install-phase! plan journal-path 'installed)
    (record-install-phase! plan journal-path 'restarting)
    (define restart-result ((install-plan-restart plan)))
    (record-install-phase! plan journal-path 'restarted)
    (record-install-phase! plan journal-path 'checking)
    (unless (health-check)
      (error 'execute-install-plan! "installed update failed its health check"))
    (record-install-phase! plan journal-path 'healthy)
    (record-install-phase! plan journal-path 'committing)
    (commit)
    (record-install-phase! plan journal-path 'committed)
    (when journal-path (delete-install-journal! journal-path))
    restart-result))

(define (recover-install-plan! plan journal-path #:commit [commit void])
  ;; Recovery is deliberately conservative: a journal describes one exact
  ;; signed candidate and its paths. A different plan cannot consume it.
  ;; Rollback callbacks must be idempotent because a process may stop after the
  ;; rollback side effect but before the final phase is durably recorded.
  (define record (read-install-journal journal-path))
  (define phase (journal-phase record))
  (unless (and phase (journal-matches-plan? record plan))
    (raise-arguments-error 'recover-install-plan!
                           "install transaction journal does not match the plan"
                           "journal" journal-path))
  (case phase
    [(healthy committing)
     ;; The health gate passed before either phase was written. Commit must be
     ;; idempotent because recovery may repeat it after the side effect but
     ;; before the final phase reaches disk.
     (record-install-phase! plan journal-path 'committing)
     (commit)
     (record-install-phase! plan journal-path 'committed)
     (delete-install-journal! journal-path)
     'committed]
    [(committed)
     (delete-install-journal! journal-path)
     'committed]
    [(rolled-back)
     (delete-install-journal! journal-path)
     'rolled-back]
    [else
     (unless (rollback-allowed? plan)
       (raise-arguments-error
        'recover-install-plan!
        "interrupted install cannot be rolled back by signed policy"
        "phase" phase
        "journal" journal-path))
     (record-install-phase! plan journal-path 'rollback-started)
     (with-handlers ([exn:fail?
                      (lambda (e)
                        (record-install-phase! plan journal-path 'rollback-failed)
                        (raise e))])
       ((install-plan-rollback plan)))
     (record-install-phase! plan journal-path 'rolled-back)
     (delete-install-journal! journal-path)
     'rolled-back]))
