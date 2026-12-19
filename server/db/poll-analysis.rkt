#lang racket/base
(require db/base racket/contract/base racket/list racket/match
         "../domain.rkt" "../domain/poll-analysis.rkt" "query.rkt")
(provide
 (contract-out
  [filter-answers (-> connection? id/c id/c id/c (or/c #f answer-filter?))]
  [compare-runs (-> connection? id/c id/c id/c (or/c #f comparison?))]))

;; A FilterRow holds one target option's counts alongside its run's respondent counts.
(struct filter-row (run-id group-voters overall-voters option) #:transparent)
;; A PairRow holds the participants counted once for this pair of options.
(struct pair-row (row column count) #:transparent)

;; Vector -> FilterRow
;; decodes an option and the respondent counts for its run
(define (decode-filter-row row)
  (match-define (vector run-id group-voters overall-voters option-id group-count overall-count) row)
  (filter-row run-id group-voters overall-voters (filtered-option option-id group-count overall-count)))

;; Connection Id Id Id -> (or Natural #f)
;; checks source membership and returns the group size, including zero
(define-query (source-group-size c session-id run-id option-id) #:maybe-value
  "SELECT count(v.participant_id)
   FROM poll_runs r JOIN run_options o ON o.poll_run_id = r.id
   LEFT JOIN vote_options v ON v.poll_run_id = r.id AND v.option_id = o.id
   WHERE r.session_id = $1 AND r.id = $2 AND o.id = $3
   GROUP BY o.id")

;; Connection Id Id Id -> [Listof FilterRow]
;; counts final ballots separately from option selections, so multi-choice votes count once per respondent
(define-query (filtered-rows c session-id run-id option-id) #:rows decode-filter-row
  "WITH targets AS (
     SELECT r.id, r.opened_at
     FROM poll_runs r JOIN polls p ON p.id = r.poll_id
     WHERE r.session_id = $1 AND (r.id <> $2 OR p.kind IN ('multi', 'word-cloud-multi'))
   ), matching AS (
     SELECT participant_id FROM vote_options WHERE poll_run_id = $2 AND option_id = $3
   ), respondents AS (
     SELECT v.poll_run_id, count(*) AS overall, count(m.participant_id) AS matched
     FROM targets t JOIN votes v ON v.poll_run_id = t.id
     LEFT JOIN matching m USING (participant_id)
     GROUP BY v.poll_run_id
   ), selections AS (
     SELECT v.option_id, count(*) AS overall, count(m.participant_id) AS matched
     FROM targets t JOIN vote_options v ON v.poll_run_id = t.id
     LEFT JOIN matching m USING (participant_id)
     GROUP BY v.option_id
   )
   SELECT t.id, coalesce(r.matched, 0), coalesce(r.overall, 0),
          o.id, coalesce(s.matched, 0), coalesce(s.overall, 0)
   FROM targets t JOIN run_options o ON o.poll_run_id = t.id
   LEFT JOIN respondents r ON r.poll_run_id = t.id
   LEFT JOIN selections s ON s.option_id = o.id
   ORDER BY t.opened_at, t.id, o.idx")

;; [NonEmptyListof FilterRow] -> FilteredRun
;; collects all the options for one target run
(define (collect-filtered-run rows)
  (match-define (filter-row id group-voters overall-voters _) (first rows))
  (filtered-run id group-voters overall-voters (map filter-row-option rows)))

;; Connection Id Id Id -> (or AnswerFilter #f)
;; summarizes how voters who chose one answer responded, including co-selections in a multi-choice source run
(define (filter-answers c session-id run-id option-id)
  (define size (source-group-size c session-id run-id option-id))
  (and size
       (answer-filter size
                      (map collect-filtered-run
                           (group-by filter-row-run-id (filtered-rows c session-id run-id option-id))))))

;; Vector -> PairRow
;; decodes one cell and the number of paired respondents for each of its options
(define (decode-pair-row row)
  (match-define (vector row-id row-voters column-id column-voters count) row)
  (pair-row (compared-option row-id row-voters) (compared-option column-id column-voters) count))

;; Connection Id Id Id -> (or Natural #f)
;; returns the number of paired respondents when both distinct runs belong to the session
(define-query (paired-size c session-id row-run column-run) #:maybe-value
  "SELECT (SELECT count(*) FROM votes a JOIN votes b USING (participant_id)
            WHERE a.poll_run_id = r.id AND b.poll_run_id = c.id)
   FROM poll_runs r JOIN poll_runs c USING (session_id)
   WHERE r.session_id = $1 AND r.id = $2 AND c.id = $3 AND r.id <> c.id")

;; Connection Id Id -> [Listof PairRow]
;; enumerates option pairs and aggregates only ballots cast in both runs
(define-query (paired-rows c row-run column-run) #:rows decode-pair-row
  "WITH paired AS (
     SELECT participant_id FROM votes a JOIN votes b USING (participant_id)
     WHERE a.poll_run_id = $1 AND b.poll_run_id = $2
   ), first_answers AS (
     SELECT v.participant_id, v.option_id FROM paired p JOIN vote_options v USING (participant_id)
     WHERE v.poll_run_id = $1
   ), second_answers AS (
     SELECT v.participant_id, v.option_id FROM paired p JOIN vote_options v USING (participant_id)
     WHERE v.poll_run_id = $2
   ), first_counts AS (
     SELECT option_id, count(*) AS voters FROM first_answers GROUP BY option_id
   ), second_counts AS (
     SELECT option_id, count(*) AS voters FROM second_answers GROUP BY option_id
   ), pair_counts AS (
     SELECT a.option_id AS row_id, b.option_id AS column_id, count(*) AS voters
     FROM first_answers a JOIN second_answers b USING (participant_id)
     GROUP BY a.option_id, b.option_id
   )
   SELECT r.id, coalesce(a.voters, 0), c.id, coalesce(b.voters, 0), coalesce(p.voters, 0)
   FROM run_options r CROSS JOIN run_options c
   LEFT JOIN first_counts a ON a.option_id = r.id
   LEFT JOIN second_counts b ON b.option_id = c.id
   LEFT JOIN pair_counts p ON p.row_id = r.id AND p.column_id = c.id
   WHERE r.poll_run_id = $1 AND c.poll_run_id = $2
   ORDER BY r.idx, c.idx")

;; Natural [Listof PairRow] -> Comparison
;; builds an aligned matrix and its axes in authored order
(define (collect-comparison size cells)
  (define rows (group-by pair-row-row cells))
  (comparison size
              (map (λ (r) (pair-row-row (first r))) rows)
              (if (null? rows) '() (map pair-row-column (first rows)))
              (map (λ (r) (map pair-row-count r)) rows)))

;; Connection Id Id Id -> (or Comparison #f)
;; compares final option selections by voters who answered both runs
(define (compare-runs c session-id row-run column-run)
  (define size (paired-size c session-id row-run column-run))
  (and size (collect-comparison size (paired-rows c row-run column-run))))
