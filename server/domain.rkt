#lang racket/base
;; Domain data, one struct per concept. SQL rows become these in db/repo.rkt; hashes and JSON
;; exist only at the edges (http/json.rkt). Contracts are enforced on construction.
(require racket/contract/base racket/match racket/list racket/string "qa.rkt" "domain/parse.rkt")
(provide id/c kind/c time/c overlay/c status/c
         max-question-length max-label-length min-options max-options
         (contract-out
          [parse-kind (->* (any/c) (any/c) kind/c)]
          [struct choice-poll ([response-mode response-mode/c])]
          [struct word-cloud ([response-mode response-mode/c])]
          [struct cloud-word ([value string?])]
          [make-cloud-word (-> any/c cloud-word?)]
          [kind->string (-> kind/c string?)]
          [struct limits ([max-upload-bytes natural-number/c] [storage-quota-bytes (or/c natural-number/c #f)]
                          [plan (or/c string? #f)])]
          [struct user ([id id/c] [email (or/c string? #f)] [email-verified? boolean?] [name string?]
                        [status status/c])]
          [struct presentation ([id id/c] [title string?] [page-count id/c]
                                [created-at time/c] [archived-at (or/c time/c #f)])]
          [struct access ([owner? boolean?] [view? boolean?] [edit? boolean?] [moderate? boolean?]
                          [copy? boolean?] [results? boolean?])]
          [struct share ([email string?] [edit? boolean?] [moderate? boolean?] [copy? boolean?] [results? boolean?])]
          [struct owner ([email string?] [name string?])]
          [struct deck ([presentation presentation?] [owner owner?] [access access?])]
          [struct presentation-listing ([deck deck?] [live-sessions natural-number/c])]
          [listing-id (-> presentation-listing? id/c)]
          [struct option ([id id/c] [idx natural-number/c] [label string?] [exclusive? boolean?])]
          [struct option-draft ([label string?] [exclusive? boolean?])]
          [make-option-draft (-> any/c any/c option-draft?)]
          [struct poll ([id id/c] [presentation-id id/c] [slide (or/c id/c #f)] [position natural-number/c]
                        [question string?] [kind kind/c] [options (listof option?)] [has-runs? boolean?]
                        [show-results? boolean?] [archived-at (or/c time/c #f)] [allow-additional? boolean?])]
          [struct poll-draft ([slide (or/c id/c #f)] [question string?] [kind kind/c] [options (listof option-draft?)]
                              [show-results? boolean?] [allow-additional? boolean?])]
          [make-poll-draft (-> any/c any/c any/c any/c any/c any/c poll-draft?)]
          [struct stage ([slide id/c] [overlay (or/c overlay/c #f)] [rotation (or/c poll-rotation? #f)])]
          [struct poll-rotation ([paused? boolean?] [advance natural-number/c])]
          [struct qr-overlay ()]
          [struct poll-overlay ([run-id id/c] [revealed? boolean?])]
          [struct session ([id id/c] [presentation-id id/c] [code string?] [screen-code string?] [label string?]
                           [current-slide id/c] [started-at time/c] [ended-at (or/c time/c #f)])]
          [struct session-view ([session session?] [audience-url string?] [screen-url string?])]
          [struct vote ([participant string?] [option-ids (listof id/c)])]
          [struct poll-run ([id id/c] [poll-id id/c] [question string?] [kind kind/c]
                            [opened-at time/c] [closed-at (or/c time/c #f)]
                            [options (listof option?)] [votes ballots?] [allow-additional? boolean?])]
          [choice-count-refusal (-> (or/c kind/c #f) (listof id/c) (or/c 'single-choice #f))]
          [ballot-refusal (-> kind/c (listof option?) (listof id/c) (or/c 'single-choice 'invalid #f))]
          [struct exported-vote ([session-code string?] [session-label string?] [presentation-title string?]
                                 [run-id id/c] [opened-at time/c] [poll-id id/c] [slide (or/c id/c #f)]
                                 [question string?] [kind kind/c] [option-idx natural-number/c] [option-label string?]
                                 [participant string?] [voted-at time/c])]
          [ballots? (-> any/c boolean?)]
          [empty-ballots ballots?]
          [votes->ballots (-> (listof vote?) ballots?)]
          [ballots-cast (-> ballots? string? (listof id/c) ballots?)]
          [ballots-add (-> ballots? string? id/c (listof option?) ballots?)]
          [ballots-union (-> ballots? ballots? (listof option?) ballots?)]
          [ballots-choice (-> ballots? string? (or/c (listof id/c) #f))]
          [ballots-tally (-> ballots? id/c natural-number/c)]
          [ballots-voters (-> ballots? natural-number/c)]
          [struct option-count ([id id/c] [idx natural-number/c] [label string?] [count natural-number/c])]
          [struct run-result ([run-id id/c] [poll-id id/c] [slide (or/c id/c #f)] [question string?] [kind kind/c]
                              [opened-at time/c] [closed-at (or/c time/c #f)] [total-voters natural-number/c]
                              [peak-audience (or/c natural-number/c #f)] [median-seconds (or/c real? #f)]
                              [changed-voters (or/c natural-number/c #f)] [options (listof option-count?)])]
          [struct results-totals ([unique-voters natural-number/c] [peak-audience (or/c natural-number/c #f)]
                                  [median-seconds (or/c real? #f)] [changed-votes (or/c natural-number/c #f)]
                                  [changed-voters (or/c natural-number/c #f)])]
          [struct session-results ([session session?] [presentation presentation?] [totals results-totals?]
                                   [runs (listof run-result?)])]))

;; An Id is a Natural: a database key (bigint).
(define id/c exact-nonnegative-integer?)
;; A ResponseMode is one of 'single or 'multi.
(define response-mode/c (or/c 'single 'multi))

;; Any Symbol -> ResponseMode
;; establishes a poll's submission mode
(define (parse-response-mode mode _)
  (unless (memq mode '(single multi))
    (domain-error! 'kind "response mode must be single or multi"))
  mode)

;; A ChoicePoll is a (choice-poll ResponseMode): a poll with predefined answers.
(struct choice-poll (response-mode) #:transparent #:guard parse-response-mode)

;; A WordCloud is a (word-cloud ResponseMode): a poll with text responses.
(struct word-cloud (response-mode) #:transparent #:guard parse-response-mode)

;; A Kind is one of ChoicePoll or WordCloud.
(define kind/c (or/c choice-poll? word-cloud?))

;; Any [Any] -> Kind
;; decodes the external name of a poll kind and its word-cloud configuration
(define (parse-kind raw [multiple? #f])
  (when (and (member raw '("single" "multi")) multiple?)
    (domain-error! 'multiple_responses "multiple_responses requires a word cloud"))
  (match raw
    ["single" (choice-poll 'single)]
    ["multi" (choice-poll 'multi)]
    ["word-cloud"
     (word-cloud (match multiple?
                   [#f 'single]
                   [#t 'multi]
                   [_ (domain-error! 'multiple_responses "multiple_responses must be a boolean")]))]
    [_ (domain-error! 'kind "kind must be single, multi or word-cloud")]))

;; Kind -> String
;; encodes the public name of a poll kind
(define (kind->string kind)
  (match kind
    [(choice-poll mode) (symbol->string mode)]
    [(word-cloud _) "word-cloud"]))

;; Any Symbol -> String
;; a word or short phrase, normalized so differently capitalized submissions count together
(define (parse-cloud-word raw _)
  (unless (string? raw) (domain-error! 'word "word must be a string"))
  (define normalized (string-foldcase (string-trim raw)))
  (unless (and (<= 1 (string-length normalized) 80)
               (not (for/or ([c (in-string normalized)]) (eq? (char-general-category c) 'cc))))
    (domain-error! 'word "word must contain 1 to 80 characters without control characters"))
  (string->immutable-string normalized))

;; A CloudWord is a (cloud-word String): a normalized, bounded response.
(struct cloud-word (value) #:transparent #:guard parse-cloud-word)

;; Any -> CloudWord
;; parses a submitted word into a trusted response
(define (make-cloud-word raw) (cloud-word raw))
;; A Time is a String: an ISO-8601 UTC timestamp, formatted by the database.
(define time/c string?)
;; A Status is "active" or "suspended": whether a user may log in and use the app.
(define status/c (or/c "active" "suspended"))

;; A Limits is a (limits Natural (or Natural #f) (or String #f))
;; interp. the largest single PDF a user may upload, the bytes of PDFs they may store (#f means unlimited)
;; and the name of their plan as shown to them (#f means none).
(struct limits (max-upload-bytes storage-quota-bytes plan) #:transparent)

;; A User is a (user Id (or String #f) Boolean String Status)
;; interp. a person who logged in: email (#f when no provider gave one), whether it is trusted for linking
;; and for receiving shares, display name and status.
(struct user (id email email-verified? name status) #:transparent)

;; A Presentation is a (presentation Id String Id Time (or Time #f))
;; interp. an uploaded PDF deck with its page count; archived-at is #f while active.
(struct presentation (id title page-count created-at archived-at) #:transparent)

;; An Access is an (access Boolean Boolean Boolean Boolean Boolean Boolean)
;; interp. what a user may do with a deck: owner? view? edit? moderate? copy? results?
(struct access (owner? view? edit? moderate? copy? results?) #:transparent)

;; A Share is a (share String Boolean Boolean Boolean Boolean)
;; interp. what the owner granted to a verified email (lowercase): edit? moderate? copy? results?
(struct share (email edit? moderate? copy? results?) #:transparent)

;; An Owner is an (owner String String)
;; interp. the display email ("" when the owner has none) and name of a deck's owner.
(struct owner (email name) #:transparent)

;; A Deck is a (deck Presentation Owner Access)
;; interp. a presentation as one user sees it: who owns it and what that user may do with it.
(struct deck (presentation owner access) #:transparent)

;; A PresentationListing is a (presentation-listing Deck Natural)
;; interp. a deck plus the number of its sessions still live.
(struct presentation-listing (deck live-sessions) #:transparent)

;; PresentationListing -> Id
;; the id of the listed presentation.
(define (listing-id l) (presentation-id (deck-presentation (presentation-listing-deck l))))

;; An Option is an (option Id Natural String Boolean)
;; interp. one answer of a poll or run; an exclusive answer must be chosen alone.
(struct option (id idx label exclusive?) #:transparent)

;; Natural
;; the poll bounds, shared by every front end (REST, MCP): question and option label lengths, option count
(define max-question-length 500)
(define max-label-length 200)
(define min-options 2)
(define max-options 30)

;; Any Any Symbol -> (values String Boolean)
;; constructs a bounded, nonblank answer definition
(define (parse-option-draft label exclusive? _)
  (unless (and (string? label) (<= 1 (string-length label) max-label-length))
    (domain-error! 'label (format "label must be a string of 1 to ~a characters" max-label-length)))
  (define trimmed (string-trim label))
  (when (string=? trimmed "") (domain-error! 'options "option labels must not be blank"))
  (unless (boolean? exclusive?) (domain-error! 'exclusive "exclusive must be a boolean"))
  (values (string->immutable-string trimmed) exclusive?))

;; An OptionDraft is an (option-draft String Boolean).
;; interp. a bounded, nonblank answer label and whether it must be selected alone.
(struct option-draft (label exclusive?) #:transparent #:guard parse-option-draft)

;; Any Any -> OptionDraft
;; parses untrusted answer fields into a trusted definition
(define (make-option-draft label exclusive?) (option-draft label exclusive?))

;; A Poll is a (poll Id Id (or Id #f) Natural String Kind [Listof Option] Boolean Boolean (or Time #f) Boolean)
;; interp. a question attached to a slide (#f = none); has-runs? once it was ever opened;
;; show-results? when opening it shows its results on the screen right away;
;; archived-at is #f while active; allow-additional? permits editors to append run-local answers.
(struct poll (id presentation-id slide position question kind options has-runs? show-results? archived-at allow-additional?)
  #:transparent)

;; Any Any Any Any Any Any Symbol -> (values (or Id #f) String Kind [Listof OptionDraft] Boolean Boolean)
;; constructs a poll definition whose content rules hold; slide bounds depend on its presentation
(define (parse-poll-draft slide question kind options show-results? allow-additional? _)
  (unless (or (not slide) (exact-positive-integer? slide))
    (domain-error! 'slide "slide must be null or a positive integer"))
  (unless (and (string? question) (<= 1 (string-length question) max-question-length))
    (domain-error! 'question (format "question must be a string of 1 to ~a characters" max-question-length)))
  (unless (or (choice-poll? kind) (word-cloud? kind))
    (domain-error! 'kind "kind must be single, multi or word-cloud"))
  (cond [(word-cloud? kind)
         (unless (null? options) (domain-error! 'options "word clouds cannot have preset options"))
         (when allow-additional? (domain-error! 'allow_additional_answers "word clouds cannot have editor-added options"))]
        [else
         (unless (and (list? options) (<= min-options (length options) max-options) (andmap option-draft? options))
           (domain-error! 'options (format "options must have ~a to ~a items" min-options max-options)))])
  (when (and (equal? kind (choice-poll 'single)) (ormap option-draft-exclusive? options))
    (domain-error! 'options "exclusive options require multiple choice"))
  (unless (boolean? show-results?) (domain-error! 'show_results "show_results must be a boolean"))
  (unless (boolean? allow-additional?) (domain-error! 'allow_additional_answers "allow_additional_answers must be a boolean"))
  (values slide (string->immutable-string question) kind
          options show-results? allow-additional?))

;; A PollDraft is a (poll-draft (or Id #f) String Kind [Listof OptionDraft] Boolean Boolean).
;; interp. bounded poll content: choice polls have min-options to max-options answers, and exclusive
;; answers require multi choice; word clouds have no predefined or editor-added answers.
(struct poll-draft (slide question kind options show-results? allow-additional?)
  #:transparent #:guard parse-poll-draft)

;; Any Any Any Any Any Any -> PollDraft
;; parses untrusted poll fields into a trusted definition
(define (make-poll-draft slide question kind options show-results? allow-additional?)
  (poll-draft slide question kind options show-results? allow-additional?))

;; An Overlay is one of:
;;  - (qr-overlay)             interp. the join QR + URL covers the slide
;;  - (poll-overlay Id Boolean)   interp. run <id> of the session covers the slide; #t = its results are shown
;;  - (qa-overlay (or Id #f)) interp. generic Q&A invitation or one moderated question
;; A live session shows (or Overlay #f); #f = only the slide. More kinds are further variants.
(struct qr-overlay () #:transparent)
(struct poll-overlay (run-id revealed?) #:transparent)
;; A PollRotation is a (poll-rotation Boolean Natural)
;; interp. whether the poll's auto-advance is paused and how many times the presenter advanced it.
(struct poll-rotation (paused? advance) #:transparent)
;; A Stage is a (stage Id (or Overlay #f) (or PollRotation #f))
;; interp. the slide, its overlay, and any page commands for the current poll overlay.
(struct stage (slide overlay rotation) #:transparent)
(define overlay/c (or/c qr-overlay? poll-overlay? qa-overlay?))

;; A Session is a (session Id Id String String String Id Time (or Time #f))
;; interp. a live lecture over a presentation, joined by its code; screen-code is the presenter-only
;; code of the projector screen and the PDF; ended-at is #f while live.
(struct session (id presentation-id code screen-code label current-slide started-at ended-at) #:transparent)

;; A SessionView is a (session-view Session String String)
;; interp. a session with the public URLs derived from the configured base URL.
(struct session-view (session audience-url screen-url) #:transparent)

;; A Vote is a (vote String [Listof Id])
;; interp. a participant's chosen option ids, ordered by option idx.
(struct vote (participant option-ids) #:transparent)

;; An ExportedVote is one selected option of a recorded ballot, with its lecture and poll context.
(struct exported-vote (session-code session-label presentation-title run-id opened-at poll-id slide
                                    question kind option-idx option-label participant voted-at) #:transparent)

;; (or Kind #f) [Listof Id] -> (or 'single-choice #f)
;; identifies a single-choice ballot with multiple selections
(define (choice-count-refusal kind ids)
  (and (equal? kind (choice-poll 'single)) (pair? ids) (pair? (cdr ids)) 'single-choice))

;; Kind [Listof Option] [Listof Id] -> (or 'single-choice 'invalid #f)
;; checks a ballot against the options offered by its run
(define (ballot-refusal kind options ids)
  (or (and (word-cloud? kind) 'invalid)
      (choice-count-refusal kind ids)
      (and (or (null? ids) (check-duplicates ids)
               (for/or ([id (in-list ids)])
                 (define o (findf (λ (o) (= id (option-id o))) options))
                 (or (not o) (and (option-exclusive? o) (pair? (cdr ids))))))
           'invalid)))

;; A Ballots is a (ballots (Hash String [Listof Id]) (Hash Id Natural))
;; interp. each participant's chosen option ids (ordered by option idx) and how many participants
;; chose each option (zero counts are absent), kept in step.
(struct ballots (choices counts) #:transparent)

;; Ballots
(define empty-ballots (ballots (hash) (hash)))

;; [Listof Vote] -> Ballots
;; the ballots of the votes cast so far
(define (votes->ballots votes)
  (for/fold ([b empty-ballots]) ([v votes]) (ballots-cast b (vote-participant v) (vote-option-ids v))))

;; Ballots String [Listof Id] -> Ballots
;; the ballots with the participant's choice replacing their earlier one, if any
(define (ballots-cast b participant ids)
  (match-define (ballots choices counts) b)
  (define without-old (shift-counts counts (hash-ref choices participant '()) sub1))
  (ballots (hash-set choices participant ids) (shift-counts without-old ids add1)))

;; Ballots String [Listof Id] -> Ballots
;; records an ordered superset of the participant's earlier choices, incrementing only new responses
(define (ballots-extend b participant ids)
  (match-define (ballots choices counts) b)
  (define previous (hash-ref choices participant '()))
  (define added (filter (λ (id) (not (memv id previous))) ids))
  (if (null? added) b
      (ballots (hash-set choices participant ids) (shift-counts counts added add1))))

;; Ballots String Id [Listof Option] -> Ballots
;; appends one response to the participant's ballot in option index order, idempotently
(define (ballots-add b participant id options)
  (define previous (or (ballots-choice b participant) '()))
  (if (memv id previous) b
      (ballots-extend b participant (sort (cons id previous) < #:key (option-indexer options)))))

;; [Listof Option] -> (Id -> Natural)
;; an index lookup for ordering selections within the given run
(define (option-indexer options)
  (define indices (for/hasheqv ([o options]) (values (option-id o) (option-idx o))))
  (λ (id) (hash-ref indices id)))

;; Ballots Ballots [Listof Option] -> Ballots
;; merges append-only ballots from two snapshots, preserving option index order
(define (ballots-union b other options)
  (define index-of (option-indexer options))
  (for/fold ([result b]) ([(participant ids) (in-hash (ballots-choices other))])
    (define previous (or (ballots-choice result participant) '()))
    (define combined (sort (remove-duplicates (append previous ids)) < #:key index-of))
    (ballots-extend result participant combined)))

;; (Hash Id Natural) [Listof Id] (Natural -> Natural) -> (Hash Id Natural)
;; the counts with `change` applied to the count of each id; a count that reaches zero is dropped
(define (shift-counts counts ids change)
  (for/fold ([counts counts]) ([id ids])
    (define n (change (hash-ref counts id 0)))
    (if (zero? n) (hash-remove counts id) (hash-set counts id n))))

;; Ballots String -> (or [Listof Id] #f)
;; the participant's chosen option ids, if they voted
(define (ballots-choice b participant) (hash-ref (ballots-choices b) participant #f))

;; Ballots Id -> Natural
;; how many participants chose the option
(define (ballots-tally b id) (hash-ref (ballots-counts b) id 0))

;; Ballots -> Natural
;; how many participants voted
(define (ballots-voters b) (hash-count (ballots-choices b)))

;; A PollRun is a (poll-run Id Id String Kind Time (or Time #f) [Listof Option] Ballots Boolean)
;; interp. one opening of a poll; options and addition permission are captured for this run.
(struct poll-run (id poll-id question kind opened-at closed-at options votes allow-additional?) #:transparent)

;; An OptionCount is an (option-count Id Natural String Natural)
;; interp. an option of a run's poll with the number of votes that chose it (zero included).
(struct option-count (id idx label count) #:transparent)

;; A RunResult is a (run-result Id Id (or Id #f) String Kind Time (or Time #f) Natural
;;                              (or Natural #f) (or Real #f) (or Natural #f) [Listof OptionCount])
;; interp. the outcome of one run: voters, the most audience connected while it was open, the median
;; seconds from opening to a voter's first vote, the voters who changed their answer (#f = not
;; recorded, for votes cast before engagement tracking), and the options in idx order.
(struct run-result (run-id poll-id slide question kind opened-at closed-at total-voters peak-audience
                           median-seconds changed-voters options)
  #:transparent)

;; A ResultsTotals is a (results-totals Natural (or Natural #f) (or Real #f) (or Natural #f) (or Natural #f))
;; interp. session-wide engagement: distinct voters, the session's peak audience, the median seconds to
;; first vote over all votes, and the answer changes made and the voters who made them (#f = not recorded).
(struct results-totals (unique-voters peak-audience median-seconds changed-votes changed-voters) #:transparent)

;; A SessionResults is a (session-results Session Presentation ResultsTotals [Listof RunResult])
;; interp. everything the results page shows; runs are oldest first.
(struct session-results (session presentation totals runs) #:transparent)

(module+ test
  (require rackunit)
  (test-case "poll kinds round trip at the boundary"
    (for ([kind (list (choice-poll 'single) (choice-poll 'multi))])
      (check-equal? (parse-kind (kind->string kind)) kind))
    (check-exn exn:domain? (λ () (parse-kind "unknown")))
    (check-exn exn:domain? (λ () (parse-kind 'single))))
  (test-case "word clouds establish their own configuration and response invariants"
    (check-equal? (parse-kind "word-cloud") (word-cloud 'single))
    (check-equal? (parse-kind "word-cloud" #t) (word-cloud 'multi))
    (check-equal? (kind->string (word-cloud 'multi)) "word-cloud")
    (check-exn exn:domain? (λ () (parse-kind "multi" #t)))
    (check-exn exn:domain? (λ () (parse-kind "word-cloud" "yes")))
    (for ([invalid (list #f #t "single" 'unknown)])
      (check-exn exn:domain? (λ () (word-cloud invalid)))
      (check-exn exn:domain? (λ () (choice-poll invalid))))
    (define draft (make-poll-draft #f "Q" (word-cloud 'single) '() #f #f))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [allow-additional? #t])))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [options (list (option-draft "x" #f))])))
    (check-equal? (cloud-word-value (make-cloud-word "  Straße  ")) "strasse")
    (for ([invalid (list "" "  " #f (string #\nul) (make-string 81 #\a))])
      (check-exn exn:domain? (λ () (make-cloud-word invalid)))))
  (test-case "poll drafts establish content invariants for every caller"
    (define options (list (option-draft " A " #f) (option-draft "B" #f)))
    (define draft (poll-draft #f "Q" (choice-poll 'single) options #f #f))
    (check-equal? (option-draft-label (car (poll-draft-options draft))) "A")
    (check-exn exn:domain? (λ () (option-draft " \t " #f)))
    (check-exn exn:domain? (λ () (option-draft (make-string 201 #\a) #f)))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [options '()])))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [options (make-list 31 (car options))])))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [question ""])))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [slide 0])))
    (define exclusive (cons (option-draft "Neither" #t) options))
    (check-exn exn:domain? (λ () (struct-copy poll-draft draft [options exclusive])))
    (check-true (poll-draft? (struct-copy poll-draft draft [kind (choice-poll 'multi)] [options exclusive]))))

  (test-case "untrusted poll fields produce domain failures and text cannot change after parsing"
    (check-exn exn:domain? (λ () (make-option-draft #f #f)))
    (check-exn exn:domain? (λ () (make-poll-draft #f #f (choice-poll 'single) '() #f #f)))
    (check-exn exn:domain? (λ () (make-poll-draft #f "Q" 'unknown '() #f #f)))
    (define raw (string-copy "Answer"))
    (define answer (option-draft raw #f))
    (string-fill! raw #\space)
    (check-equal? (option-draft-label answer) "Answer")
    (check-true (immutable? (option-draft-label answer)))
    (define kind (string-copy "single"))
    (define question (string-copy "Q"))
    (define draft (make-poll-draft #f question (parse-kind kind) (list answer answer) #f #f))
    (string-fill! kind #\space)
    (string-fill! question #\space)
    (check-equal? (poll-draft-kind draft) (choice-poll 'single))
    (check-equal? (poll-draft-question draft) "Q"))

  (test-case "ballot refusal distinguishes choice count from invalid options"
    (define options (list (option 1 0 "Yes" #f) (option 2 1 "Neither" #t)))
    (check-equal? (ballot-refusal (choice-poll 'single) options '(1 2)) 'single-choice)
    (for ([ids '(() (1 1) (3) (1 2))])
      (check-equal? (ballot-refusal (choice-poll 'multi) options ids) 'invalid))
    (check-false (ballot-refusal (choice-poll 'multi) options '(2))))

  (define b1 (ballots-cast (ballots-cast empty-ballots "a" '(1)) "b" '(1)))

  (test-case "ballots-cast: a new voter, a changed vote and a multi-choice vote"
    (for ([row (list ;; before, participant, ids, expected choices, expected tallies of options 1 2 3
                (list empty-ballots "a" '(1)   (hash "a" '(1)) '(1 0 0))
                (list b1            "c" '(2)   (hash "a" '(1) "b" '(1) "c" '(2)) '(2 1 0))
                (list b1            "a" '(2)   (hash "a" '(2) "b" '(1)) '(1 1 0))
                (list b1            "a" '(1)   (hash "a" '(1) "b" '(1)) '(2 0 0))
                (list b1            "a" '(1 3) (hash "a" '(1 3) "b" '(1)) '(2 0 1))
                (list b1            "a" '(2 3) (hash "a" '(2 3) "b" '(1)) '(1 1 1)))])
      (match-define (list before who ids choices tallies) row)
      (define after (ballots-cast before who ids))
      (check-equal? (ballots-choices after) choices)
      (check-equal? (for/list ([id '(1 2 3)]) (ballots-tally after id)) tallies)
      (check-equal? (ballots-voters after) (hash-count choices))))

  (test-case "ballots: votes->ballots agrees with casting, unknown voters have no choice"
    (check-equal? (votes->ballots (list (vote "a" '(1)) (vote "b" '(1)))) b1)
    (check-equal? (votes->ballots '()) empty-ballots)
    (check-false (ballots-choice b1 "z"))
    (check-equal? (ballots-choice b1 "a") '(1))
    (check-equal? (ballots-cast (ballots-cast b1 "a" '(2)) "a" '(1)) b1)))
