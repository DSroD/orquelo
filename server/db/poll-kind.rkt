#lang racket/base
(require racket/contract/base racket/match "../domain.rkt")
(provide (contract-out [db->kind (-> string? kind/c)]
                       [kind->db (-> kind/c string?)]))

;; String -> Kind
;; decodes a persisted poll type, including the word-cloud submission mode
(define (db->kind raw)
  (match raw
    ["word-cloud-single" (word-cloud 'single)]
    ["word-cloud-multi" (word-cloud 'multi)]
    ["single" (choice-poll 'single)]
    ["multi" (choice-poll 'multi)]
    [_ (error 'db->kind "unknown stored poll kind: ~a" raw)]))

;; Kind -> String
;; preserves the complete poll configuration in the stored discriminator
(define (kind->db kind)
  (match kind
    [(word-cloud 'single) "word-cloud-single"]
    [(word-cloud 'multi) "word-cloud-multi"]
    [_ (kind->string kind)]))

(module+ test
  (require rackunit)
  (for ([kind (list (choice-poll 'single) (choice-poll 'multi) (word-cloud 'single) (word-cloud 'multi))])
    (check-equal? (db->kind (kind->db kind)) kind)))
