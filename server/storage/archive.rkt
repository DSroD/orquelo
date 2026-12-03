#lang racket/base
;; Temporary representations of stored PDFs; the callback may consume the staged file with store-put!.
(require racket/contract/base racket/file racket/port file/gzip file/gunzip "store.rkt")
(provide (contract-out
          [call-with-compressed-pdf
           (-> store? pdf-key? path-string? exact-nonnegative-integer?
               (-> (or/c path? #f) any/c) any/c)]
          [call-with-restored-pdf
           (-> store? pdf-key? path-string? exact-nonnegative-integer? (-> path? any/c) any/c)]))

;; Directory (Path -> X) -> X
;; removes a staging file on every exit, unless the callback already moved it into storage
(define (call-with-staging-file dir proc)
  (make-directory* dir)
  (define tmp (make-temporary-file "tmp-archive~a" #f dir))
  (dynamic-wind void (λ () (proc tmp)) (λ () (when (file-exists? tmp) (delete-file tmp)))))

;; Store Key (InputPort -> X) -> X
;; opens the stored object and closes its input port on every exit
(define (call-with-source store key proc)
  (define in (store-open store key))
  (unless in (error 'pdf-archive "stored PDF is missing"))
  (dynamic-wind void (λ () (proc in)) (λ () (close-input-port in))))

;; InputPort (Bytes Natural -> Void) -> InputPort
;; observes each source read without taking ownership of its port
(define (observed-input in observe)
  (make-input-port/read-to-peek
   'pdf-archive
   (λ (buffer)
     (define n (read-bytes-avail!* buffer in))
     (when (exact-nonnegative-integer? n) (observe buffer n))
     n)
   #f void))

;; Store Key Directory Natural ((or Path #f) -> X) -> X
;; stages gzip only when smaller; rejects a source whose size differs from its recorded size
(define (call-with-compressed-pdf store key dir expected proc)
  (call-with-source store key
    (λ (in)
      (define read-size 0)
      (define counted
        (observed-input in (λ (_ n)
                             (set! read-size (+ read-size n))
                             (when (> read-size expected) (error 'pdf-archive "PDF size differs from its recorded size")))))
      (dynamic-wind
       void
       (λ ()
         (call-with-staging-file dir
           (λ (tmp)
             (call-with-output-file tmp #:exists 'truncate
               (λ (out) (gzip-through-ports counted out #f 0)))
             (unless (= read-size expected) (error 'pdf-archive "PDF size differs from its recorded size"))
             (proc (and (< (file-size tmp) expected) tmp)))))
       (λ () (close-input-port counted))))))

;; OutputPort Natural -> OutputPort
;; rejects decompressed data before it can exceed the recorded original size
(define (bounded-output out expected)
  (define written 0)
  (make-output-port
   'restored-pdf always-evt
   (λ (buffer start end _nonblock? _breakable?)
     (when (> (+ written (- end start)) expected)
       (error 'pdf-archive "restored PDF exceeds its recorded size"))
     (define n (write-bytes buffer out start end))
     (set! written (+ written n))
     n)
   void))

;; Path Bytes Natural -> Void
;; checks the gzip footer explicitly: gunzip-through-ports does not validate CRC32 or ISIZE
(define (check-footer tmp footer expected)
  (unless (and (= (bytes-length footer) 8)
               (= (integer-bytes->integer footer #f #f 4 8) (modulo expected (expt 2 32))))
    (error 'pdf-archive "invalid gzip size footer"))
  (define-values (_read _written crc)
    (call-with-input-file tmp
      (λ (in)
        (define sink (open-output-nowhere))
        (dynamic-wind void (λ () (deflate in sink)) (λ () (close-output-port sink))))))
  (unless (= crc (integer-bytes->integer footer #f #f 0 4))
    (error 'pdf-archive "invalid gzip checksum")))

;; Store Key Directory Natural (Path -> X) -> X
;; stages and verifies the exact original-size PDF, rejecting corrupt archives
(define (call-with-restored-pdf store key dir expected proc)
  (call-with-source store key
    (λ (in)
      (define footer #"")
      (define observed
        (observed-input in
                        (λ (buffer n)
                          (define tail (bytes-append footer (subbytes buffer 0 n)))
                          (set! footer (subbytes tail (max 0 (- (bytes-length tail) 8)))))))
      (dynamic-wind
       void
       (λ ()
         (call-with-staging-file dir
           (λ (tmp)
             (call-with-output-file tmp #:exists 'truncate
               (λ (out)
                 (define bounded (bounded-output out expected))
                 (dynamic-wind void (λ () (gunzip-through-ports observed bounded))
                               (λ () (close-output-port bounded)))))
             (unless (eof-object? (read-byte observed)) (error 'pdf-archive "trailing gzip data"))
             (unless (= (file-size tmp) expected) (error 'pdf-archive "restored PDF differs from its recorded size"))
             (check-footer tmp footer expected)
             (proc tmp))))
       (λ () (close-input-port observed))))))

(module+ test
  (require rackunit "local.rkt")
  (define content (bytes-append #"%PDF-1.7\n" (make-bytes 65536 97)))
  (define key "1-abcdefghij.pdf")
  (define packed-key "1-abcdefghij.pdf.gz")
  (define (with-dir proc)
    (define dir (make-temporary-file "orquelo-archive~a" 'directory))
    (dynamic-wind void (λ () (proc dir)) (λ () (delete-directory/files dir))))
  (define (put-bytes store dir key bytes)
    (define tmp (make-temporary-file "source~a" #f dir))
    (call-with-output-file tmp #:exists 'truncate (λ (out) (write-bytes bytes out)))
    (store-put! store key tmp))
  (define (pack store dir)
    (call-with-compressed-pdf store key dir (bytes-length content)
      (λ (tmp) (check-true (path? tmp)) (store-put! store packed-key tmp))))
  (test-case "lossless round trip; callbacks may consume staged files"
    (with-dir (λ (dir)
      (define store (local-store dir))
      (put-bytes store dir key content)
      (check-true (< (pack store dir) (bytes-length content)))
      (call-with-restored-pdf store packed-key dir (bytes-length content)
        (λ (tmp) (check-equal? (file->bytes tmp) content)))
      (check-equal? (sort (map path->string (directory-list dir)) string<?) (list key packed-key)))))
  (test-case "no savings retains the original object"
    (with-dir (λ (dir)
      (define store (local-store dir))
      (put-bytes store dir key #"%PDF-x")
      (call-with-compressed-pdf store key dir 6 (λ (tmp) (check-false tmp)))
      (check-equal? (map path->string (directory-list dir)) (list key)))))
  (test-case "wrong source size and callback failures leave no staging files"
    (with-dir (λ (dir)
      (define store (local-store dir))
      (put-bytes store dir key content)
      (for ([size (list 1 (add1 (bytes-length content)))])
        (check-exn exn:fail? (λ () (call-with-compressed-pdf store key dir size void))))
      (check-exn exn:fail? (λ () (call-with-compressed-pdf store key dir (bytes-length content)
                                 (λ (_) (error 'test "callback failure")))))
      (check-equal? (map path->string (directory-list dir)) (list key)))))
  (test-case "corruption, truncation and wrong restored sizes are rejected"
    (with-dir (λ (dir)
      (define store (local-store dir))
      (put-bytes store dir key content)
      (pack store dir)
      (for ([size (list 1 (add1 (bytes-length content)))])
        (check-exn exn:fail? (λ () (call-with-restored-pdf store packed-key dir size void))))
      (define packed (file->bytes (build-path dir packed-key)))
      (define bad-crc (bytes-copy packed))
      (bytes-set! bad-crc (- (bytes-length bad-crc) 8) (bitwise-xor 1 (bytes-ref bad-crc (- (bytes-length bad-crc) 8))))
      (for ([bad (list #"bad header" (subbytes packed 0 (- (bytes-length packed) 8)) bad-crc (bytes-append packed #"trailing"))])
        (call-with-output-file (build-path dir packed-key) #:exists 'truncate (λ (out) (write-bytes bad out)))
        (check-exn exn:fail? (λ () (call-with-restored-pdf store packed-key dir (bytes-length content) void))))
      (check-equal? (sort (map path->string (directory-list dir)) string<?) (list key packed-key)))))
  (test-case "a failed source read closes its port and cleans up"
    (with-dir (λ (dir)
      (define closed? #f)
      (define source (make-input-port 'failed (λ (_) (error 'test "read failed")) #f (λ () (set! closed? #t))))
      (define store (make-store (λ (_key _path) 0) (λ (_) source) void (λ (_from _to) (void))))
      (check-exn exn:fail? (λ () (call-with-compressed-pdf store key dir 100 void)))
      (check-true closed?)
      (check-equal? (directory-list dir) '()))))
  (test-case "missing objects and failed restore callbacks leave no staging files"
    (with-dir (λ (dir)
      (define store (local-store dir))
      (check-exn exn:fail? (λ () (call-with-compressed-pdf store key dir 100 void)))
      (check-exn exn:fail? (λ () (call-with-restored-pdf store packed-key dir 100 void)))
      (check-equal? (directory-list dir) '())
      (put-bytes store dir key content)
      (pack store dir)
      (check-exn exn:fail? (λ () (call-with-restored-pdf store packed-key dir (bytes-length content)
                                 (λ (_) (error 'test "callback failure")))))
      (check-equal? (sort (map path->string (directory-list dir)) string<?) (list key packed-key))))))
