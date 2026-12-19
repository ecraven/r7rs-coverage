;; Generates index.html from errors.csv.
;; Pure R7RS-small: runs under curry (`curry stats.scm`) or any other R7RS Scheme.
(import (scheme base)
        (scheme write)
        (scheme file)
        (scheme char))

;;; --- small utilities (no SRFI dependencies) ---

(define (symbol<? a b)
  (string<? (symbol->string a) (symbol->string b)))

(define (sort-list less? lst)
  (define (merge a b)
    (cond ((null? a) b)
          ((null? b) a)
          ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
          (else (cons (car a) (merge (cdr a) b)))))
  (define (split lst)
    (if (or (null? lst) (null? (cdr lst)))
        (values lst '())
        (let-values (((a b) (split (cddr lst))))
          (values (cons (car lst) a) (cons (cadr lst) b)))))
  (if (or (null? lst) (null? (cdr lst)))
      lst
      (let-values (((a b) (split lst)))
        (merge (sort-list less? a) (sort-list less? b)))))

;; Split STR on CH, keeping empty fields.
(define (split-string str ch)
  (let loop ((chars (string->list str)) (cur '()) (acc '()))
    (cond ((null? chars)
           (reverse (cons (list->string (reverse cur)) acc)))
          ((char=? (car chars) ch)
           (loop (cdr chars) '() (cons (list->string (reverse cur)) acc)))
          (else (loop (cdr chars) (cons (car chars) cur) acc)))))

(define (emit . items)
  (for-each display items))

;;; --- tiny mutable tables (alists keyed with equal?) ---

(define (make-table) (list '*table*))
(define (table-ref t key default)
  (let ((e (assoc key (cdr t))))
    (if e (cdr e) default)))
(define (table-set! t key val)
  (let ((e (assoc key (cdr t))))
    (if e
        (set-cdr! e val)
        (set-cdr! t (cons (cons key val) (cdr t))))))
(define (table->alist t) (cdr t))
(define (table-walk t proc)
  (for-each (lambda (e) (proc (car e) (cdr e))) (cdr t)))

;; (nested-put! table value key1 key2 ...)
(define (nested-put! t val key . keys)
  (if (null? keys)
      (table-set! t key val)
      (let ((sub (table-ref t key #f)))
        (if sub
            (apply nested-put! sub val keys)
            (let ((new (make-table)))
              (table-set! t key new)
              (apply nested-put! new val keys))))))

;; (nested-get table default key1 key2 ...)
(define (nested-get t default . keys)
  (let loop ((t t) (keys keys))
    (cond ((null? keys) t)
          ((and (pair? t) (eq? (car t) '*table*))
           (let ((sub (table-ref t (car keys) '*missing*)))
             (if (eq? sub '*missing*) default (loop sub (cdr keys)))))
          (else default))))

;;; --- data ---

(define (read-data)
  (with-input-from-file "errors.csv"
    (lambda ()
      (let loop ((lines '()))
        (let ((line (read-line)))
          (if (eof-object? line)
              (map (lambda (x) (split-string x #\,))
                   (reverse lines))
              (loop (cons line lines))))))))

(define *data* (make-table))
(define *schemes* '())
(define *groups* '())
(define *tests* (make-table))

(define (symbol-downcase s)
  (string->symbol (string-downcase (symbol->string s))))

(define-syntax push
  (syntax-rules ()
    ((push x lst)
     (set! lst (cons x lst)))))

;; Layout: group -> test name -> comments -> scheme => result
(define (parse-data)
  (for-each
   (lambda (d)
     (let* ((impl (list-ref d 0))
            (version (list-ref d 1))
            (scheme (string->symbol (string-append impl "-" version)))
            (group (string->symbol (list-ref d 2)))
            (result (symbol-downcase (string->symbol (list-ref d 3))))
            (name (list-ref d 4))
            (comments (apply string-append (list-tail d 5))))
       (nested-put! *data* result group name comments scheme)
       (unless (memq scheme *schemes*)
         (push scheme *schemes*))
       (unless (memq group *groups*)
         (push group *groups*))
       (unless (member name (table-ref *tests* group '()))
         (table-set! *tests* group (cons name (table-ref *tests* group '()))))))
   (read-data)))

(define (get-res group test)
  (table->alist (nested-get *data* '() group test)))

(define *current-id* 0)

(define (next-id)
  (let ((res (string-append "id" (number->string *current-id*))))
    (set! *current-id* (+ 1 *current-id*))
    res))

(define *console* (current-error-port))

(define (group-stats data group scheme)
  (let ((gr (nested-get data #f group))
        (pos 0)
        (neg 0))
    (table-walk gr
      (lambda (k function)
        (table-walk function
          (lambda (k test)
            (let ((r (table-ref test scheme #f)))
              (if r
                  (case r
                    ((ok) (set! pos (+ pos 1)))
                    ((error) (set! neg (+ neg 1)))
                    (else (error "unknown result" r)))
                  (emit "ERROR: no result for " group " " scheme "\n" )))))))
    (string-append
     (if (zero? pos) "" (string-append "<small class=\"ok\">" (number->string pos) "</small>✓"))
     " "
     (if (zero? neg) "" (string-append "<small class=\"error\">" (number->string neg) "</small>×")))))

(define (format-stats)
  (set! *data* (make-table))
  (set! *schemes* '())
  (set! *groups* '())
  (set! *tests* (make-table))
  (set! *current-id* 0)
  (parse-data)
  (let ((scheme-list (sort-list symbol<? *schemes*)))
    (with-output-to-file "index.html"
      (lambda ()
        (emit "<html><head><meta charset=\"utf-8\"/></head><body>\n")
(display "<style>
body { max-width: 1800px; }
.group { font-size: 130%; border-top: 2px solid grey; border-bottom: 1px solid grey; }
.testname { font-style: italic; font-size: 80%; font-weight: lighter; }
.offset { margin-left: 1em; }
.selected { background-color: #060; }
.ok { color: #0b0; }
.error { color: #b00; }
.details { color: #888; font-size: 70%; }
table { margin: 0; padding: 0; cell-padding: 0; width: 100%; border-collapse: collapse; }
th { position: sticky; top: 0; background-color: white; }
td { text-align: center; }
tr td:first-child { text-align: right; width: 10em; }
tbody tr:hover { background-color: #ddd; }
</style>

<script>
document.addEventListener(\"DOMContentLoaded\", function() {
  function hideAllTests() {
    for(var el of document.getElementsByClassName(\"test-summary\")) {
//      $(el).removeClass(\"selected\");
    }
    for(var el of document.getElementsByClassName(\"test\")) {
      el.style.display = \"none\";
    }
  }
  function showTests(id) {
//    $('#' + id).addClass(\"selected\");
    for(var el of document.getElementsByClassName(\"test\")) {
    console.log(\"checking for \" + id);
      if(el.getAttribute(\"data-child-of\") == id) {
        console.log(\"checking against \" + el.getAttribute(\"data-child-of\") + \" -> \" + el.getAttribute(\"data-child-of\") == id);
        el.style.display = \"table-row\";
      }
    }
  }
  for(var el of document.getElementsByClassName(\"test-summary\")) {
    var item = el;
    item.onclick = function(t) { hideAllTests(); showTests(t.currentTarget.id);
    };
  }
  hideAllTests();
});
</script>")
        (emit "<table><thead><tr>")
        (for-each (lambda (scheme)
                    (if (symbol? scheme)
                        (let* ((parts (split-string (symbol->string scheme) #\-))
                               (name (car parts))
                               (version (cadr parts)))
                          (emit "<th>" name "<br/><small>" version "</small></th>"))
                        (emit "<th>" scheme "</th>")))
                  (cons "" scheme-list))
        (emit "</tr></thead><tbody>")
        (for-each
         (lambda (group)
           (emit "<tr class=\"group\"><td>" (symbol->string group) "</td>")
           (for-each (lambda (scheme)
                       (emit "<td>" (group-stats *data* group scheme) "</td>"))
                     scheme-list)
           (emit "</tr>\n")
           (for-each
            (lambda (test)
              (let ((r (get-res group test))
                    (id (next-id)))
                (emit "<tr id=\"" id "\" class=\"test-summary\"><td>" test "</td>\n")
                (for-each
                 (lambda (scheme)
                   (let* ((x (map (lambda (res)
                                    (if (eq? 'error (table-ref (cdr res) scheme 'error)) 0 1))
                                  r))
                          (ok (apply + x))
                          (total (length x)))
                     (emit "<td class=\""
                           (if (= ok total) 'ok (if (= ok 0) 'error 'partial))
                           "\">"
                           (if (= ok total) "✓" (if (= 0 ok) "×" "◑"))
                           "<span class=\"details\">" ok "/" total "</span></td>\n")))
                 scheme-list)
                (emit "</tr>\n")
                (for-each
                 (lambda (res)
                   (emit "<tr data-child-of=\"" id "\" class=\"test\"><td><span class=\"testname offset\">"
                         (if (string=? "" (car res)) test (car res))
                         "</span></td>\n")
                   (for-each (lambda (scheme)
                               (let ((x (table-ref (cdr res) scheme 'unknown)))
                                 (emit "<td class=\"" (if (eq? 'ok x) "ok" "error") "\">"
                                       (if (eq? x 'ok) "✓" "×") "</td>")))
                             scheme-list)
                   (emit "</tr>"))
                 (sort-list (lambda (a b) (string<? (car a) (car b))) r))))
            (sort-list string<? (table-ref *tests* group '()))))
         (sort-list symbol<? *groups*))
        (emit "</tbody></table></body></html>")))))

(format-stats)
