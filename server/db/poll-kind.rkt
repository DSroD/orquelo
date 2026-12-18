#lang racket/base
(require racket/contract/base racket/match "../domain.rkt")
(provide (contract-out [db->kind (-> string? kind/c)]
                       [kind->db (-> kind/c string?)]))

;; String -> Kind
;; decodes a persisted poll type, including the word-cloud submission mode
(define (db->kind raw)
  (match raw
    ["word-cloud-single" (word-cloud #f)]
    ["word-cloud-multi" (word-cloud #t)]
    ["single" 'single]
    ["multi" 'multi]
    [_ (error 'db->kind "unknown stored poll kind: ~a" raw)]))

;; Kind -> String
;; preserves the complete poll configuration in the stored discriminator
(define (kind->db kind)
  (match kind
    [(word-cloud #f) "word-cloud-single"]
    [(word-cloud #t) "word-cloud-multi"]
    [_ (kind->string kind)]))

(module+ test
  (require rackunit)
  (for ([kind (list 'single 'multi (word-cloud #f) (word-cloud #t))])
    (check-equal? (db->kind (kind->db kind)) kind)))
