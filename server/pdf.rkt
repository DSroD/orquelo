#lang racket/base
;; PDF storage metadata, independent of the storage implementation.
(require racket/contract/base)
(provide (contract-out
          [struct pdf-object ([key string?] [stored-bytes exact-nonnegative-integer?]
                              [original-bytes exact-nonnegative-integer?]
                              [encoding (or/c "identity" "gzip")]
                              [archived-at (or/c string? #f)])]))

;; A PdfObject is a (pdf-object String Natural Natural Encoding (or String #f)).
;; interp. the current stored representation, its charged and original sizes, and archive timestamp.
;; Encoding is "identity" for the uploaded bytes or "gzip" for a lossless archived representation.
(struct pdf-object (key stored-bytes original-bytes encoding archived-at) #:transparent)
