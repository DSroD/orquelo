#lang racket/base
;; Archive orchestration against Postgres with storage failures injected at effect boundaries.
(require rackunit racket/file racket/port db
         "support.rkt" "../config.rkt" "../db/accounts.rkt" "../db/conn.rkt" "../db/repo.rkt"
         "../domain.rkt" "../pdf.rkt" "../http/archive.rkt" "../http/deps.rkt" "../http/json.rkt"
         "../live/hub.rkt" "../metrics/app.rkt" "../storage/local.rkt" "../storage/store.rkt")

;; Bytes: a compressible upload whose exact bytes must survive restoration.
(define original (bytes-append #"%PDF-1.4\n" (make-bytes 16384 65)))

;; Connection (Deps User Id Store Path -> Any) -> Any
;; runs a case with an active deck, isolated storage and pooled connections
(define (with-deck c body)
  (define dir (make-temporary-file "orquelo-archive-workflow~a" 'directory))
  (define cust (make-custodian))
  (dynamic-wind
   void
   (λ ()
     (parameterize ([current-custodian cust])
       (define owner (new-owner! c))
       (define id (new-deck! c owner "Archive" 2 (bytes-length original)))
       (define store (local-store dir))
       (define key (new-pdf-key id))
       (define tmp (build-path dir "upload"))
       (call-with-output-file tmp (λ (out) (write-bytes original out)))
       (store-put! store key tmp)
       (set-pdf-key! c id key)
       (define cfg (load-config (hash-set* minimal-env "DATABASE_URL" (test-db-url)
                                         "UPLOAD_DIR" (path->string dir))))
       (define metrics (make-app-metrics))
       (define d (deps cfg (make-pool (test-db-url)) (make-hub (λ (code) #f)) metrics store
                       (λ (connection uid) (limits 104857600 #f #f))))
       (body d (get-user c owner) id store dir)))
   (λ () (custodian-shutdown-all cust) (delete-directory/files dir))))

;; Store [#:put (Key Path -> Natural)] [#:delete (Key -> Void)] -> Store
;; overrides only the effect under test while preserving ordinary local reads and copies
(define (intercept store #:put [put (λ (key path) (store-put! store key path))]
                         #:delete [delete (λ (key) (store-delete! store key))])
  (make-store put (λ (key) (store-open store key)) delete
              (λ (from to) (store-copy! store from to))))

;; Store String -> Bytes
;; reads an object and closes its port
(define (stored-bytes store key)
  (define in (store-open store key))
  (dynamic-wind void (λ () (port->bytes in)) (λ () (close-input-port in))))

;; String -> (Any -> Boolean)
;; recognizes the public conflict or quota error expected by a case
(define (api-code? code)
  (λ (e) (and (exn:api? e) (equal? (exn:api-code e) code))))

(module+ test
  (cond
    [(test-db-url)
     (define c (fresh-db!))
     (dynamic-wind void (λ () (run-tests c)) (λ () (disconnect c)))]
    [else (eprintf "SKIPPED archive-workflow-test: TEST_DATABASE_URL not set (use scripts/with-ephemeral-pg)\n")]))

;; Connection -> Void
;; failures before commit preserve the current object; cleanup failure after commit preserves success
(define (run-tests c)
  (test-case "a failed upload removes its candidate and preserves the original PDF and accounting"
    (with-deck c
      (λ (d me id store dir)
        (define before (presentation-pdf-object c id))
        (define failing
          (intercept store #:put (λ (key path)
                                  (store-put! store key path)
                                  (error 'upload "injected upload failure"))))
        (check-exn #rx"injected upload failure"
                   (λ () (archive-deck! (struct-copy deps d [store failing]) me id #t)))
        (check-equal? (presentation-pdf-object c id) before)
        (check-equal? (storage-used c (user-id me)) (bytes-length original))
        (check-equal? (stored-bytes store (pdf-object-key before)) original)
        (check-equal? (map path->string (directory-list dir)) (list (pdf-object-key before))))))

  (test-case "a concurrent state change rejects the commit and removes the uploaded candidate"
    (with-deck c
      (λ (d me id store dir)
        (define before (presentation-pdf-object c id))
        (define racing
          (intercept store #:put (λ (key path)
                                  (define bytes (store-put! store key path))
                                  (set-archived! c id #t)
                                  bytes)))
        (check-exn (api-code? "deck_changed")
                   (λ () (archive-deck! (struct-copy deps d [store racing]) me id #t)))
        (define after (presentation-pdf-object c id))
        (check-equal? (pdf-object-key after) (pdf-object-key before))
        (check-equal? (pdf-object-stored-bytes after) (pdf-object-stored-bytes before))
        (check-true (string? (pdf-object-archived-at after)))
        (check-equal? (stored-bytes store (pdf-object-key after)) original)
        (check-equal? (map path->string (directory-list dir)) (list (pdf-object-key before))))))

  (test-case "a lost commit response never deletes the newly referenced archive"
    (with-deck c
      (λ (d me id store dir)
        (define before (presentation-pdf-object c id))
        (define ambiguous
          (intercept store #:put (λ (key path)
                                  (define size (store-put! store key path))
                                  (check-equal?
                                   (commit-pdf-archive! c (deps-limits d) (user-id me) id before
                                                        key size "gzip" #t (λ (connection owner) (void)))
                                   'ok)
                                  (error 'commit "lost commit response"))))
        (check-exn #rx"lost commit response"
                   (λ () (archive-deck! (struct-copy deps d [store ambiguous]) me id #t)))
        (define archived (presentation-pdf-object c id))
        (check-equal? (pdf-object-encoding archived) "gzip")
        (check-not-equal? (pdf-object-key archived) (pdf-object-key before))
        (check-true (file-exists? (build-path dir (pdf-object-key archived))))
        (check-equal? (storage-used c (user-id me)) (pdf-object-stored-bytes archived))
        (archive-deck! d me id #f)
        (check-equal? (stored-bytes store (pdf-object-key (presentation-pdf-object c id))) original))))

  (test-case "an unverifiable failed candidate is retained when the database is unavailable"
    (with-deck c
      (λ (d me id store dir)
        (define before (presentation-pdf-object c id))
        (define unavailable? #f)
        (define database
          (virtual-connection
           (λ ()
             (if unavailable?
                 (error 'database "injected database unavailable")
                 (connect-direct (test-db-url))))))
        (define candidate #f)
        (define failing
          (intercept store #:put (λ (key path)
                                  (store-put! store key path)
                                  (set! candidate key)
                                  (set! unavailable? #t)
                                  (error 'upload "injected upload failure during database outage"))))
        (check-exn #rx"injected upload failure during database outage"
                   (λ () (archive-deck! (struct-copy deps d [db database] [store failing]) me id #t)))
        (check-equal? (presentation-pdf-object c id) before)
        (check-equal? (stored-bytes store (pdf-object-key before)) original)
        (check-true (file-exists? (build-path dir candidate)))
        (check-equal? (length (directory-list dir)) 2))))

  (test-case "quota refusal after staging restoration leaves the archive and removes the candidate"
    (with-deck c
      (λ (d me id store dir)
        (archive-deck! d me id #t)
        (define archived (presentation-pdf-object c id))
        (define uploads 0)
        (define observed (intercept store #:put (λ (key path)
                                                 (set! uploads (add1 uploads))
                                                 (store-put! store key path))))
        (define limited (struct-copy deps d [store observed]
                                     [limits (λ (connection uid)
                                               (limits 1 (pdf-object-stored-bytes archived) #f))]))
        (check-exn (api-code? "quota_exceeded") (λ () (archive-deck! limited me id #f)))
        (check-equal? uploads 1)
        (check-equal? (presentation-pdf-object c id) archived)
        (check-equal? (storage-used c (user-id me)) (pdf-object-stored-bytes archived))
        (check-equal? (map path->string (directory-list dir)) (list (pdf-object-key archived))))))

  (test-case "failure to delete the obsolete object does not undo a committed archive"
    (with-deck c
      (λ (d me id store dir)
        (define before (presentation-pdf-object c id))
        (define failing (intercept store #:delete (λ (key) (error 'delete "injected cleanup failure"))))
        (check-not-exn (λ () (archive-deck! (struct-copy deps d [store failing]) me id #t)))
        (define archived (presentation-pdf-object c id))
        (check-equal? (pdf-object-encoding archived) "gzip")
        (check-true (string? (pdf-object-archived-at archived)))
        (check-not-equal? (pdf-object-key archived) (pdf-object-key before))
        (check-equal? (storage-used c (user-id me)) (pdf-object-stored-bytes archived))
        (check-equal? (length (directory-list dir)) 2)
        (archive-deck! d me id #f)
        (check-equal? (stored-bytes store (pdf-object-key (presentation-pdf-object c id))) original))))

  (test-case "a corrupt gzip cannot replace the archived reference or increase its quota charge"
    (with-deck c
      (λ (d me id store dir)
        (archive-deck! d me id #t)
        (define archived (presentation-pdf-object c id))
        (define path (build-path dir (pdf-object-key archived)))
        (call-with-output-file path #:exists 'truncate (λ (out) (write-bytes #"not gzip" out)))
        (check-exn exn:fail? (λ () (archive-deck! d me id #f)))
        (check-equal? (presentation-pdf-object c id) archived)
        (check-equal? (storage-used c (user-id me)) (pdf-object-stored-bytes archived))
        (check-equal? (map path->string (directory-list dir)) (list (pdf-object-key archived)))))))
