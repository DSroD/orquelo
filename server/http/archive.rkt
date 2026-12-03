#lang racket/base
;; Archive transitions stage a new representation before atomically switching the database reference.
(require racket/contract/base
         "../config.rkt" "../db/repo.rkt" "../domain.rkt" "../pdf.rkt"
         "../storage/archive.rkt" "../storage/store.rkt"
         "deps.rkt" "json.rkt" "lookup.rkt")
(provide (contract-out [archive-deck! (-> deps? user? id/c boolean? void?)]))

;; Deps String -> Void
;; removes an unreferenced object; a cleanup failure must not undo a committed transition
(define (remove-unused-pdf! d key)
  (with-handlers ([exn:fail? (λ (e) (log-warning "PDF cleanup failed for ~a: ~a" key (exn-message e)))])
    (after-db d (λ () (store-delete! (deps-store d) key)))))

;; Deps Id String -> Void
;; verifies a failed transition before cleanup: a lost COMMIT response may still have committed
(define (remove-failed-candidate! d id key)
  (with-handlers ([exn:fail? (λ (e) (log-warning "Retaining PDF candidate ~a: cannot verify its reference: ~a" key (exn-message e)))])
    (after-db d void)
    (when (pdf-unreferenced? (deps-db d) id key)
      (remove-unused-pdf! d key))))

;; Any -> Void
;; translates the repository's transition outcome into an API error
(define (transition-result! result)
  (case result
    [(ok) (void)]
    [(changed) (api-error! 409 "deck_changed" "the deck changed; reload it and try again")]
    [(session-live) (api-error! 409 "session_live" "a lecture is live; end it before archiving the presentation")]
    [(quota-exceeded) (api-error! 413 "quota_exceeded" "free storage space before restoring this presentation")]
    [else (not-found! "presentation not found")]))

;; Deps User Id PdfObject String Natural String Boolean -> Void
;; commits the reference and quota change together, including the edition's capacity notification
(define (commit-archive! d me id expected key bytes encoding archived?)
  (transition-result!
   (commit-pdf-archive! (deps-db d) (deps-limits d) (user-id me) id expected
                        key bytes encoding archived? (current-deck-removed!))))

;; Deps User Id PdfObject Boolean Path -> Void
;; uploads a fresh object, switches its reference, then removes the obsolete representation
(define (replace-pdf! d me id expected archived? path)
  (define key (new-pdf-key id #:gzip? archived?))
  (define committed? #f)
  (dynamic-wind
   void
   (λ ()
     (define bytes (after-db d (λ () (store-put! (deps-store d) key path))))
     ;; A break between the commit and the flag must never delete the newly referenced object.
     (parameterize-break #f
       (commit-archive! d me id expected key bytes (if archived? "gzip" "identity") archived?)
       (set! committed? #t)))
   (λ ()
     (if committed?
         (remove-unused-pdf! d (pdf-object-key expected))
         (remove-failed-candidate! d id key)))))

;; Deps User Id PdfObject Boolean -> Void
;; changes only the archive timestamp when no replacement representation is needed
(define (retain-pdf! d me id expected archived?)
  (commit-archive! d me id expected (pdf-object-key expected) (pdf-object-stored-bytes expected)
                   (pdf-object-encoding expected) archived?))

;; Deps User Id PdfObject Boolean -> Void
;; stages gzip or restores the original PDF without retaining a database lease during storage IO
(define (transform-pdf! d me id expected archived?)
  (define store (deps-store d))
  (define dir (config-upload-dir (deps-cfg d)))
  (define key (pdf-object-key expected))
  (define original-size (pdf-object-original-bytes expected))
  (cond
    [archived?
     (after-db d
       (λ ()
         (call-with-compressed-pdf store key dir original-size
           (λ (path)
             (if path (replace-pdf! d me id expected #t path) (retain-pdf! d me id expected #t))))))]
    [(equal? (pdf-object-encoding expected) "gzip")
     (after-db d
       (λ ()
         (call-with-restored-pdf store key dir original-size
           (λ (path) (replace-pdf! d me id expected #f path)))))]
    [else (retain-pdf! d me id expected #f)]))

;; Deps User Id Boolean -> Void
;; archives or restores an owner's PDF; repeated requests leave its representation untouched
(define (archive-deck! d me id archived?)
  (need-deck d me id 'owner)
  (require-enabled-deck! d id)
  (define expected (found (presentation-pdf-object (deps-db d) id) "presentation not found"))
  (unless (pdf-key? (pdf-object-key expected))
    (api-error! 409 "pdf_pending" "the PDF is still being uploaded; try again shortly"))
  (unless (eq? archived? (and (pdf-object-archived-at expected) #t))
    (when (and archived? (ormap (λ (s) (not (session-ended-at s))) (list-sessions (deps-db d) id)))
      (api-error! 409 "session_live" "a lecture is live; end it before archiving the presentation"))
    (transform-pdf! d me id expected archived?)))
