#lang racket/base
;; Archive accounting and concurrent transitions against the ephemeral Postgres.
(require rackunit racket/list db "support.rkt" "../db/conn.rkt" "../db/accounts.rkt"
         "../db/repo.rkt" "../domain.rkt" "../pdf.rkt")

;; Connection Id -> Limits
;; generous limits for setup and ordinary transitions
(define (roomy c owner) (limits 1000 #f #f))

;; Connection Id Natural -> Id
;; a ready PDF owned by owner, with a known original size
(define (ready-deck! c owner bytes)
  (define id (new-deck! c owner "Archive" 1 bytes))
  (set-pdf-key! c id (format "~a-aaaaaaaaaa.pdf" id))
  id)

;; Connection Id Id -> (or Symbol #f)
;; archives a setup deck as a twenty-byte gzip representation
(define (archive! c owner id)
  (commit-pdf-archive! c roomy owner id (presentation-pdf-object c id)
                       (format "~a-bbbbbbbbbb.pdf.gz" id) 20 "gzip" #t void))

;; [Listof (Connection -> Any)] -> [Listof Any]
;; releases concurrent database operations together and propagates their failures to the test
(define (race actions)
  (define ready (make-channel))
  (define go (make-semaphore 0))
  (define results (make-channel))
  (for ([action (in-list actions)])
    (thread
     (λ ()
       (define c (connect-direct (test-db-url)))
       (dynamic-wind
        void
        (λ ()
          (channel-put ready #t)
          (semaphore-wait go)
          (channel-put results (with-handlers ([exn:fail? values]) (action c))))
        (λ () (disconnect c))))))
  (for ([_ (in-list actions)]) (channel-get ready))
  (for ([_ (in-list actions)]) (semaphore-post go))
  (for/list ([_ (in-list actions)])
    (define result (sync/timeout 10 results))
    (when (exn:fail? result) (raise result))
    (check-not-false result "concurrent database operation timed out")
    result))

(module+ test
  (if (test-db-url)
      (let ([c (fresh-db!)])
        (dynamic-wind void (λ () (test-suite-body c)) (λ () (disconnect c))))
      (eprintf "SKIPPED pdf-archive-test: TEST_DATABASE_URL not set (use scripts/with-ephemeral-pg)\n")))

;; Connection -> Void
;; checks charged bytes, rollback, stale sources, and serialization with competing writes
(define (test-suite-body c)
  (test-case "archive frees only saved bytes and restore ignores a reduced upload cap"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define original (presentation-pdf-object c id))
    (check-equal? (pdf-object-original-bytes original) 100)
    (define freed 0)
    (check-equal?
     (commit-pdf-archive! c roomy owner id original "1-bbbbbbbbbb.pdf.gz" 20 "gzip" #t
                          (λ (cx uid)
                            (check-eq? cx c)
                            (check-equal? uid owner)
                            (set! freed (add1 freed))))
     'ok)
    (check-equal? freed 1)
    (check-equal? (storage-used c owner) 20)
    (define archived (presentation-pdf-object c id))
    (check-equal? (pdf-object-original-bytes archived) 100)
    (check-true (string? (pdf-object-archived-at archived)))
    (check-equal? (copy-presentation! c roomy owner id) 'deck-archived)
    (check-equal? (insert-session-retrying! c id "Blocked") 'deck-archived)
    (check-equal?
     (commit-pdf-archive! c (λ (_c _uid) (limits 1 100 #f)) owner id archived
                          "1-cccccccccc.pdf" 100 "identity" #f void)
     'ok)
    (check-equal? (storage-used c owner) 100)
    (check-false (pdf-object-archived-at (presentation-pdf-object c id))))

  (test-case "an incompressible archive changes visibility without changing its size or key"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define original (presentation-pdf-object c id))
    (check-equal?
     (commit-pdf-archive! c roomy owner id original (pdf-object-key original) 100 "identity" #t
                          (λ (_c _uid) (fail "unchanged storage must not notify capacity")))
     'ok)
    (define archived (presentation-pdf-object c id))
    (check-equal? (pdf-object-stored-bytes archived) 100)
    (check-equal? (pdf-object-key archived) (pdf-object-key original))
    (check-equal?
     (commit-pdf-archive! c roomy owner id archived (pdf-object-key archived) 100 "identity" #t void)
     'ok)
    (check-equal? (presentation-pdf-object c id) archived))

  (test-case "failed capacity callback rolls back representation and quota changes"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define original (presentation-pdf-object c id))
    (check-exn #rx"capacity update failed"
               (λ ()
                 (commit-pdf-archive! c roomy owner id original "1-bbbbbbbbbb.pdf.gz" 20 "gzip" #t
                                      (λ (_c _uid) (error "capacity update failed")))))
    (check-equal? (presentation-pdf-object c id) original)
    (check-equal? (storage-used c owner) 100))

  (test-case "restoration quota refusal and stale source preserve the archived representation"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define original (presentation-pdf-object c id))
    (check-equal? (archive! c owner id) 'ok)
    (define archived (presentation-pdf-object c id))
    (check-equal?
     (commit-pdf-archive! c (λ (_c _uid) (limits 1000 99 #f)) owner id archived
                          "1-cccccccccc.pdf" 100 "identity" #f void)
     'quota-exceeded)
    (check-equal?
     (commit-pdf-archive! c roomy owner id original "1-dddddddddd.pdf.gz" 15 "gzip" #t void)
     'changed)
    (check-equal? (presentation-pdf-object c id) archived)
    (check-equal? (storage-used c owner) 20))

  (test-case "copy refuses a stale PDF representation even after the source is restored"
    (define owner (new-owner! c))
    (define copier (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define original (presentation-pdf-object c id))
    (check-equal? (archive! c owner id) 'ok)
    (define archived (presentation-pdf-object c id))
    (check-equal? (copy-presentation! c roomy copier id #:expected-pdf archived) 'deck-archived)
    (check-equal?
     (commit-pdf-archive! c roomy owner id archived "1-cccccccccc.pdf" 100 "identity" #f void)
     'ok)
    (check-equal? (copy-presentation! c roomy copier id #:expected-pdf archived) 'changed)
    (check-equal? (copy-presentation! c roomy copier id #:expected-pdf original) 'changed)
    (check-equal? (storage-used c copier) 0)
    (check-true (exact-integer?
                 (copy-presentation! c roomy copier id #:expected-pdf (presentation-pdf-object c id)))))

  (test-case "cleanup waits for a representation switch before checking the candidate reference"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define expected (presentation-pdf-object c id))
    (define key (format "~a-bbbbbbbbbb.pdf.gz" id))
    (define switched (make-semaphore 0))
    (define commit (make-semaphore 0))
    (define switching (make-channel))
    (define verifying (make-channel))
    (define verifier-ready (make-semaphore 0))
    (thread
     (λ ()
       (define cx (connect-direct (test-db-url)))
       (dynamic-wind
        void
        (λ ()
          (channel-put switching
                       (with-handlers ([exn:fail? values])
                         (commit-pdf-archive!
                          cx roomy owner id expected key 20 "gzip" #t
                          (λ (_c _uid) (semaphore-post switched) (semaphore-wait commit))))))
        (λ () (disconnect cx)))))
    (semaphore-wait switched)
    (thread
     (λ ()
       (define cx (connect-direct (test-db-url)))
       (dynamic-wind
        void
        (λ ()
          (semaphore-post verifier-ready)
          (channel-put verifying
                       (with-handlers ([exn:fail? values]) (list (pdf-unreferenced? cx id key)))))
        (λ () (disconnect cx)))))
    (semaphore-wait verifier-ready)
    (check-false (sync/timeout 0.1 verifying) "reference check must wait for the row lock")
    (semaphore-post commit)
    (check-equal? (sync/timeout 10 switching) 'ok)
    (check-equal? (sync/timeout 10 verifying) '(#f))
    (check-true (pdf-unreferenced? c id (pdf-object-key expected)))
    (check-false (pdf-unreferenced? c id key))
    (check-equal? (remove-owner-presentation! c owner id void) key)
    (check-true (pdf-unreferenced? c id key)))

  (test-case "two restores cannot spend the same remaining quota"
    (define owner (new-owner! c))
    (define decks (for/list ([_ 2]) (ready-deck! c owner 100)))
    (for ([id decks]) (check-equal? (archive! c owner id) 'ok))
    (define outcomes
      (race
       (for/list ([id decks])
         (define expected (presentation-pdf-object c id))
         (λ (cx)
           (commit-pdf-archive! cx (λ (_c _uid) (limits 1000 150 #f)) owner id expected
                                (format "~a-cccccccccc.pdf" id) 100 "identity" #f void)))))
    (check-equal? (count (λ (x) (eq? x 'ok)) outcomes) 1)
    (check-equal? (count (λ (x) (eq? x 'quota-exceeded)) outcomes) 1)
    (check-equal? (storage-used c owner) 120))

  (test-case "upload and restore serialize their quota checks"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (check-equal? (archive! c owner id) 'ok)
    (define expected (presentation-pdf-object c id))
    (define (limited _c _uid) (limits 1000 100 #f))
    (define outcomes
      (race
       (list (λ (cx) (commit-pdf-archive! cx limited owner id expected "1-cccccccccc.pdf"
                                        100 "identity" #f void))
             (λ (cx) (add-presentation! cx limited owner "Upload" 1 50)))))
    (check-equal? (count (λ (x) (eq? x 'quota-exceeded)) outcomes) 1)
    (check-true (<= (storage-used c owner) 100)))

  (test-case "session creation and archive cannot both succeed"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define expected (presentation-pdf-object c id))
    (define outcomes
      (race
       (list (λ (cx) (commit-pdf-archive! cx roomy owner id expected "1-bbbbbbbbbb.pdf.gz"
                                        20 "gzip" #t void))
             (λ (cx) (insert-session-retrying! cx id "Race")))))
    (cond
      [(member 'ok outcomes)
       (check-not-false (member 'deck-archived outcomes))
       (check-equal? (list-sessions c id) '())]
      [else
       (check-not-false (member 'session-live outcomes))
       (check-equal? (count session? outcomes) 1)
       (check-false (presentation-archived-at (get-presentation c id)))]))

  (test-case "delete and archive leave either a switched reference to remove or no row"
    (define owner (new-owner! c))
    (define id (ready-deck! c owner 100))
    (define expected (presentation-pdf-object c id))
    (define outcomes
      (race
       (list (λ (cx) (or (commit-pdf-archive! cx roomy owner id expected "1-bbbbbbbbbb.pdf.gz"
                                            20 "gzip" #t void) 'missing))
             (λ (cx) (remove-owner-presentation! cx owner id void)))))
    (check-equal? (count string? outcomes) 1)
    (check-false (presentation-pdf-object c id))
    (check-equal? (storage-used c owner) 0)))
