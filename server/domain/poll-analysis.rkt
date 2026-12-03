#lang racket/base
(require racket/contract/base "../domain.rkt")
(provide
 (contract-out
  [struct filtered-option ([id id/c] [group-count natural-number/c] [overall-count natural-number/c])]
  [struct filtered-run ([id id/c] [group-voters natural-number/c] [overall-voters natural-number/c]
                        [options (listof filtered-option?)])]
  [struct answer-filter ([group-size natural-number/c] [runs (listof filtered-run?)])]
  [struct compared-option ([id id/c] [voters natural-number/c])]
  [struct comparison ([paired-voters natural-number/c] [rows (listof compared-option?)]
                      [columns (listof compared-option?)] [counts (listof (listof natural-number/c))])]))

;; A FilteredOption counts the selections of one run option in the group and overall.
(struct filtered-option (id group-count overall-count) #:transparent)
;; A FilteredRun holds the respondent counts and all option counts for one target run.
(struct filtered-run (id group-voters overall-voters options) #:transparent)
;; An AnswerFilter holds the size of the source group and its results in the applicable runs.
(struct answer-filter (group-size runs) #:transparent)
;; A ComparedOption holds the number of paired respondents who chose this option.
(struct compared-option (id voters) #:transparent)
;; A Comparison holds both axes and a matrix in their order, including zero-count pairs.
(struct comparison (paired-voters rows columns counts) #:transparent)
