#lang racket/base

;; Agent CLI for the reference app. Rivet ships it beside the desktop host
;; as rivet-taskboard-cli (the `cli` key in rivet.rktd): a standalone program
;; that reads the same task snapshot the app uses and never needs the app
;; running. Every answer is JSON on stdout; errors go to stderr with a
;; non-zero exit code.

(require json
         racket/cmdline
         racket/format
         racket/match
         "task-store.rkt")

(define operations
  (list (hasheq 'name "tasks" 'summary "List every task as a JSON array")
        (hasheq 'name "help" 'summary "Print this operation list")))

(define (emit value)
  (write-json value)
  (newline))

(define (row->json row)
  (match-define (list id title notes status) row)
  (hasheq 'id id
          'title title
          'notes notes
          'status (symbol->string status)))

(define (list-tasks)
  (define snapshot (read-task-snapshot (task-store-root)))
  (emit (if snapshot (map row->json (cadr snapshot)) '())))

(define (print-help)
  (emit (hasheq 'name "rivet-taskboard"
                'operations operations)))

;; `--help` is answered as JSON, like every other operation.
(define (main argv)
  (if (member (and (vector? argv) (> (vector-length argv) 0) (vector-ref argv 0))
              '("--help" "-h"))
      (print-help)
      (command-line
       #:argv argv
       #:args (operation . _)
       (match operation
         ["tasks" (list-tasks)]
         ["help" (print-help)]
         [_ (eprintf "unknown operation: ~a\n" operation)
            (exit 2)]))))

(module+ main
  (main (current-command-line-arguments)))
