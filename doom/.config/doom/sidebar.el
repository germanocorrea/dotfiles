;;; $DOOMDIR/sidebar.el -*- lexical-binding: t; -*-
;; Sidebar: GitHub issues and sub-issues holding workspaces and their buffers.

(require 'cl-lib)
(require 'subr-x)
(require 'ucs-normalize)
(require 'url-util)

(defvar +sidebar-repo nil
  "GitHub \"OWNER/NAME\" holding the issues. Set in local.el.")
(defvar +sidebar-project nil
  "Number of the GitHub project whose Status field drives the issue icons.
Set in local.el.")
(defvar +sidebar-state-file
  (expand-file-name "sidebar.eld" (bound-and-true-p doom-data-dir))
  "Links, groups and cached issues. Outside the dotfiles repository, which is
public: the cache holds issue titles.")
(defvar +sidebar-todo-file
  (expand-file-name "sidebar-todos.org" (bound-and-true-p doom-data-dir))
  "Personal todos: a heading per container, named by its SIDEBAR property, with
the todos as its level 2 headings.")

(defvar +sidebar--state nil
  "Plist saved in `+sidebar-state-file'.
:issues       ((NUMBER . PLIST)...) last GitHub answer
:subs         ((NUMBER PLIST...)...) sub-issues of the open root issues
:refs         ((NUMBER . ISSUE-OR-NIL)...) branch numbers resolved to issues
:ws-links     ((WORKSPACE . CONTAINER)...) workspaces placed by hand
:tab-links    (((WORKSPACE . KEY) . CONTAINER)...) buffers placed apart
:groups       (NAME...)
:issue-groups ((NUMBER . GROUP)...)
:pins         (NUMBER...) issues added by number
:collapsed    (NODE-ID...)
:reviews      (PLIST...) open PRs that I review
A CONTAINER is (issue NUMBER), (group NAME) or (loose).")

;;; State file

(defun +sidebar--save ()
  (with-temp-file +sidebar-state-file
    (let ((print-length nil) (print-level nil) (coding-system-for-write 'utf-8))
      (prin1 +sidebar--state (current-buffer))))
  (set-file-modes +sidebar-state-file #o600))

(defun +sidebar--load ()
  (setq +sidebar--state
        (when (file-readable-p +sidebar-state-file)
          (with-temp-buffer
            (insert-file-contents +sidebar-state-file)
            (read (current-buffer))))))

;;; GitHub data

(defun +sidebar--branch-number (branch)
  "Issue or PR number in BRANCH, or nil.
Skips IDs of other trackers (ABC-1234) and numbers under 4 digits, which are
mostly versions."
  (let ((case-fold-search nil) (start 0) number)
    (while (and branch (not number)
                (string-match "\\(?:\\`\\|[-/_#]\\)\\([0-9]\\{4,\\}\\)\\(?:\\'\\|[-/_]\\)"
                              branch start))
      (let ((digits (match-string 1 branch))
            (before (substring branch 0 (match-beginning 0))))
        (setq start (match-end 1))
        (unless (string-match-p "\\(?:\\`\\|[-/_]\\)[A-Z]\\{2,\\}\\'" before)
          (setq number (string-to-number digits)))))
    number))

(defconst +sidebar--status-fragment "
fragment S on Issue {
  projectItems(first: 10) { nodes {
    project { number }
    fieldValueByName(name: \"Status\") {
      ... on ProjectV2ItemFieldSingleSelectValue { name } } } }
}")

(defconst +sidebar--review-fragment "
fragment R on PullRequest {
  headRefOid
  latestOpinionatedReviews(first: 20) { nodes { state author { login } commit { oid } } }
}")

(defconst +sidebar--fragments (concat +sidebar--status-fragment +sidebar--review-fragment "
fragment F on Issue {
  number title url state repository { nameWithOwner } ...S
  closedByPullRequestsReferences(first: 10, includeClosedPrs: true) {
    nodes { number title state url repository { nameWithOwner } ...R } }
}
fragment G on Issue { ...F parent { ...F parent { ...F parent { ...F } } } }"))

(defun +sidebar--query (numbers)
  "GraphQL query for my open issues plus the issues or PRs NUMBERS."
  (concat "query($q: String!, $owner: String!, $name: String!) {
  search(query: $q, type: ISSUE, first: 100) { nodes { ...G } }
  repository(owner: $owner, name: $name) { id "
          (mapconcat (lambda (n)
                       (format "n%d: issueOrPullRequest(number: %d) { __typename ...G
  ... on PullRequest { closingIssuesReferences(first: 5) { nodes { ...G } } } }\n" n n))
                     numbers "")
          "} }" +sidebar--fragments))

(defun +sidebar--status (node)
  "Status of the issue NODE in the configured project, or nil."
  (cl-some (lambda (item)
             (let-alist item
               (and (equal .project.number +sidebar-project)
                    .fieldValueByName.name)))
           (let-alist node .projectItems.nodes)))

(defun +sidebar--approved-p (reviews head)
  "Non-nil when REVIEWS approve the commit HEAD and none asks for changes."
  (and (seq-some (lambda (review)
                   (let-alist review
                     (and (equal .state "APPROVED") (equal .commit.oid head))))
                 reviews)
       (not (seq-some (lambda (review)
                        (equal (alist-get 'state review) "CHANGES_REQUESTED"))
                      reviews))))

(defun +sidebar--parse (json)
  "Turn the answer to `+sidebar--query' into (:issues ALIST :refs ALIST)."
  (let-alist (json-parse-string json :object-type 'alist :array-type 'list
                                :null-object nil :false-object nil)
    (unless .data.search (error "Unexpected GitHub answer: %s" (truncate-string-to-width json 200)))
    (let (issues refs)
      (cl-labels
          ((ours-p (node)
             (equal +sidebar-repo (let-alist node .repository.nameWithOwner)))
           (add (node mine)
             (let-alist node
               (let ((old (alist-get .number issues))
                     (parent (and .parent (ours-p .parent) .parent)))
                 (setf (alist-get .number issues)
                       (list :title .title :url .url :state .state
                             :mine (or mine (plist-get old :mine))
                             ;; The last level of a parent chain has no parent key.
                             :parent (if (assq 'parent node)
                                         (alist-get 'number parent)
                                       (plist-get old :parent))
                             :status (+sidebar--status node)
                             :prs (mapcar (lambda (pr)
                                            (let-alist pr
                                              (list :number .number :title .title
                                                    :state .state :url .url
                                                    :repo .repository.nameWithOwner
                                                    :approved (+sidebar--approved-p
                                                               .latestOpinionatedReviews.nodes
                                                               .headRefOid))))
                                          .closedByPullRequestsReferences.nodes)))
                 (when parent (add parent nil))))))
        (dolist (node .data.search.nodes) (add node t))
        (pcase-dolist (`(,alias . ,node) .data.repository)
          (when (string-match "\\`n\\([0-9]+\\)\\'" (symbol-name alias))
            (let* ((number (string-to-number (match-string 1 (symbol-name alias))))
                   (issue (if (equal (alist-get '__typename node) "PullRequest")
                              (seq-find #'ours-p (let-alist node .closingIssuesReferences.nodes))
                            node)))
              (when issue (add issue nil))
              (push (cons number (alist-get 'number issue)) refs)))))
      (list :issues issues :refs refs))))

(defun +sidebar--open-roots ()
  "Numbers of the open issues without a parent."
  (cl-loop for (number . issue) in (plist-get +sidebar--state :issues)
           when (and (equal (plist-get issue :state) "OPEN")
                     (not (plist-get issue :parent)))
           collect number))

(defun +sidebar--subissues-query (numbers)
  "GraphQL query for the sub-issues of the issues NUMBERS, whoever has them.
Apart from `+sidebar--query', where they would pass GitHub's node limit."
  (concat "query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) { id "
          (mapconcat (lambda (n)
                       (format "n%d: issue(number: %d) { subIssues(first: 100) { nodes {
  number title url state repository { nameWithOwner } ...S } } }\n" n n))
                     numbers "")
          "} }" +sidebar--status-fragment))

(defun +sidebar--parse-subissues (json)
  "Turn the answer to `+sidebar--subissues-query' into the :subs alist."
  (let-alist (json-parse-string json :object-type 'alist :array-type 'list
                                :null-object nil :false-object nil)
    (unless .data.repository
      (error "Unexpected GitHub answer: %s" (truncate-string-to-width json 200)))
    (cl-loop for (alias . node) in .data.repository
             for subs = (and (string-match "\\`n\\([0-9]+\\)\\'" (symbol-name alias))
                             (let-alist node .subIssues.nodes))
             when subs
             collect (cons (string-to-number (match-string 1 (symbol-name alias)))
                           (mapcar (lambda (sub)
                                     (let-alist sub
                                       (list :number .number :title .title :url .url
                                             :state .state :status (+sidebar--status sub)
                                             :repo .repository.nameWithOwner)))
                                   subs)))))

(defconst +sidebar--reviews-query (concat "
query {
  viewer { login }
  requested: search(query: \"is:open is:pr archived:false review-requested:@me\", type: ISSUE, first: 50) { nodes { ...P } }
  reviewed: search(query: \"is:open is:pr archived:false reviewed-by:@me -author:@me\", type: ISSUE, first: 50) { nodes { ...P } }
}
fragment P on PullRequest {
  number title url author { login } repository { nameWithOwner } ...R
}" +sidebar--review-fragment))

(defun +sidebar--parse-reviews (json)
  "Turn the answer to `+sidebar--reviews-query' into the :reviews list.
:approved tells that I approved the last commit."
  (let-alist (json-parse-string json :object-type 'alist :array-type 'list
                                :null-object nil :false-object nil)
    (unless (and .data.requested .data.reviewed)
      (error "Unexpected GitHub answer: %s" (truncate-string-to-width json 200)))
    (let ((me .data.viewer.login))
      (mapcar
       (lambda (pr)
         (let-alist pr
           (list :repo .repository.nameWithOwner :number .number :title .title :url .url
                 :author .author.login
                 :approved (+sidebar--approved-p
                            (seq-filter (lambda (review)
                                          (let-alist review (equal .author.login me)))
                                        .latestOpinionatedReviews.nodes)
                            .headRefOid))))
       (seq-uniq (append .data.requested.nodes .data.reviewed.nodes)
                 (lambda (a b) (equal (alist-get 'url a) (alist-get 'url b))))))))

(defvar +sidebar-statuses
  '(("In review"           "nf-md-eye"                     font-lock-function-name-face)
    ("To review"           "nf-md-eye_outline"             font-lock-function-name-face)
    ("Doing"               "nf-md-circle_half_full"        warning)
    ("To do"               "nf-md-circle_outline"          default)
    ("Pendente"            "nf-md-pause_circle_outline"    font-lock-keyword-face)
    ("Pronto para tech"    "nf-md-clipboard_check_outline" font-lock-string-face)
    ("Refinamento Tech"    "nf-md-cog_outline"             shadow)
    ("Refinamento Produto" "nf-md-lightbulb_outline"       shadow)
    ("Bucket"              "nf-md-tray"                    shadow)
    ("Done"                "nf-md-check_circle"            success))
  "Project statuses as (NAME ICON FACE), in display order.")
(defvar +sidebar-hidden-statuses '("Bucket")
  "Issues in these statuses show only when linked or added by number.")

;;; Links

(defun +sidebar--issue (number)
  (alist-get number (plist-get +sidebar--state :issues)))

(defun +sidebar--ws-container (ws)
  "Container of workspace WS: placed by hand, else from its branch."
  (or (alist-get (plist-get ws :name) (plist-get +sidebar--state :ws-links) nil nil #'equal)
      (when-let* ((number (+sidebar--branch-number (plist-get ws :branch)))
                  (issue (alist-get number (plist-get +sidebar--state :refs))))
        (list 'issue issue))
      '(loose)))

(defun +sidebar--tab-container (ws key)
  "Container of buffer KEY in workspace WS."
  (or (alist-get (cons (plist-get ws :name) key)
                 (plist-get +sidebar--state :tab-links) nil nil #'equal)
      (+sidebar--ws-container ws)))

(defun +sidebar--root-issue (number)
  (let (parent)
    (while (setq parent (plist-get (+sidebar--issue number) :parent))
      (setq number parent))
    number))

(defun +sidebar--issue-group (number)
  "Group of issue NUMBER; sub-issues are where their root issue is."
  (alist-get (+sidebar--root-issue number) (plist-get +sidebar--state :issue-groups)))

(defun +sidebar--move (id container &optional workspaces)
  "Move node ID to CONTAINER. Changes only the sidebar, never GitHub."
  (unless container (user-error "Items cannot be moved here"))
  (pcase id
    (`(ws ,name . ,_)
     (setf (alist-get name (plist-get +sidebar--state :ws-links) nil nil #'equal) container))
    (`(tab ,name ,key)
     (let ((ws (seq-find (lambda (ws) (equal name (plist-get ws :name))) workspaces)))
       ;; nil removes the link: the buffer follows its workspace again.
       (setf (alist-get (cons name key) (plist-get +sidebar--state :tab-links) nil t #'equal)
             (unless (equal container (+sidebar--ws-container ws)) container))))
    (`(issue ,number)
     (unless (eql number (+sidebar--root-issue number))
       (user-error "A sub-issue stays with its parent issue"))
     (setf (alist-get number (plist-get +sidebar--state :issue-groups) nil t)
           (pcase container
             (`(group ,name) name)
             (`(issue ,target) (+sidebar--issue-group target)))))
    (`(todo ,pos ,line) (+sidebar--cut-todo pos line container))
    (_ (user-error "This item cannot be moved"))))

(defun +sidebar--update-links (fn)
  "Replace each entry of both link lists by FN's result, dropping nil."
  (dolist (key '(:ws-links :tab-links))
    (setf (plist-get +sidebar--state key)
          (delq nil (mapcar fn (plist-get +sidebar--state key))))))

(defun +sidebar--rename-workspace (old new)
  (+sidebar--update-links
   (pcase-lambda (`(,from . ,container))
     (cons (cond ((equal from old) new)
                 ((equal (car-safe from) old) (cons new (cdr from)))
                 (t from))
           container))))

(defun +sidebar--forget-workspace (name)
  (+sidebar--update-links
   (lambda (link)
     (unless (or (equal (car link) name) (equal (car-safe (car link)) name)) link))))

(defun +sidebar--rename-tab (old new)
  (dolist (link (plist-get +sidebar--state :tab-links))
    (when (equal (cdar link) old)
      (setcar link (cons (caar link) new)))))

(defun +sidebar--forget-tab (key)
  (setf (plist-get +sidebar--state :tab-links)
        (seq-remove (lambda (link) (equal (cdar link) key))
                    (plist-get +sidebar--state :tab-links))))

;;; Groups

(defun +sidebar--check-group-name (name)
  (when (string-blank-p name) (user-error "Empty group name"))
  (when (member name (plist-get +sidebar--state :groups))
    (user-error "Group '%s' already exists" name)))

(defun +sidebar--group-add (name)
  (+sidebar--check-group-name name)
  (setf (plist-get +sidebar--state :groups)
        (append (plist-get +sidebar--state :groups) (list name))))

(defun +sidebar--group-rename (old new)
  (+sidebar--check-group-name new)
  (setf (plist-get +sidebar--state :groups)
        (cl-substitute new old (plist-get +sidebar--state :groups) :test #'equal))
  (dolist (member (plist-get +sidebar--state :issue-groups))
    (when (equal (cdr member) old) (setcdr member new)))
  (setf (plist-get +sidebar--state :collapsed)
        (cl-subst (list 'group new) (list 'group old)
                  (plist-get +sidebar--state :collapsed) :test #'equal))
  (+sidebar--update-links
   (lambda (link) (cons (car link)
                        (if (equal (cdr link) (list 'group old)) (list 'group new) (cdr link)))))
  (+sidebar--retarget-todos (list 'group old) (list 'group new)))

(defun +sidebar--group-delete (name)
  "Delete group NAME; its members return to where they would be without it."
  (setf (plist-get +sidebar--state :groups)
        (remove name (plist-get +sidebar--state :groups)))
  (setf (plist-get +sidebar--state :issue-groups)
        (seq-remove (lambda (member) (equal (cdr member) name))
                    (plist-get +sidebar--state :issue-groups)))
  (+sidebar--update-links
   (lambda (link) (unless (equal (cdr link) (list 'group name)) link)))
  (+sidebar--retarget-todos (list 'group name) '(loose)))

;;; Todos

(defun +sidebar--with-todos (fn &optional write)
  "Call FN in a buffer with the text of the todo file; with WRITE, save it.
Matches the text itself: org commands would ask for notes or log dates,
depending on the user's settings."
  (let ((case-fold-search nil)
        (live (find-buffer-visiting +sidebar-todo-file)))
    (if live
        (with-current-buffer live
          (save-excursion
            (save-restriction
              (widen)
              (goto-char (point-min))
              (prog1 (funcall fn)
                (when write (save-buffer))))))
      (with-temp-buffer
        (when (file-exists-p +sidebar-todo-file)
          (insert-file-contents +sidebar-todo-file))
        (prog1 (funcall fn)
          (when write
            (let ((coding-system-for-write 'utf-8))
              (with-file-modes #o600
                (write-region nil nil +sidebar-todo-file nil 'silent)))))))))

(defun +sidebar--read-todos ()
  "Todos in file order, as (CONTAINER . (:pos :line :done :text))."
  (+sidebar--with-todos
   (lambda ()
     (let (container todos)
       (while (re-search-forward
               (concat "^\\(?:\\(\\* \\)\\|[ \t]*:SIDEBAR: +\\(.+\\)"
                       "\\|\\*\\* \\(TODO\\|DONE\\) +\\(.+\\)\\)")
               nil t)
         (cond ((match-beginning 1) (setq container nil))
               ((match-beginning 2)
                ;; Edited by hand, it may not be a list.
                (let ((value (ignore-errors (read (match-string-no-properties 2)))))
                  (setq container (and (consp value) value))))
               (container
                (push (list container
                            :pos (match-beginning 0)
                            :line (match-string-no-properties 0)
                            :done (equal (match-string 3) "DONE")
                            :text (match-string-no-properties 4))
                      todos))))
       (nreverse todos)))))

(defun +sidebar--todo-issues (todos)
  "Numbers of the issues with an open todo in TODOS."
  (cl-loop for (container . todo) in todos
           when (and (eq (car container) 'issue) (not (plist-get todo :done)))
           collect (cadr container)))

(defun +sidebar--todo-property (container)
  "Regexp of the property line of CONTAINER, with the value as group 1."
  (format "^[ \t]*:SIDEBAR: +\\(%s\\)[ \t]*$" (regexp-quote (prin1-to-string container))))

(defun +sidebar--insert-todo (text container)
  "Insert the todo TEXT last under the heading of CONTAINER, made if missing."
  (goto-char (point-min))
  (if (re-search-forward (+sidebar--todo-property container) nil t)
      (if (re-search-forward "^\\* " nil t) (forward-line 0) (goto-char (point-max)))
    (when (= (point-min) (point-max)) (insert "#+TODO: TODO | DONE\n"))
    (goto-char (point-max))
    (unless (bolp) (insert "\n"))
    (insert (format "* %s\n:PROPERTIES:\n:SIDEBAR: %S\n:END:\n"
                    (pcase container
                      (`(issue ,n) (string-trim-right
                                     (format "#%d %s" n (or (plist-get (+sidebar--issue n) :title) ""))))
                      (`(group ,name) name)
                      (_ "Não organizados"))
                    container)))
  (unless (bolp) (insert "\n"))
  (insert (string-trim-right text) "\n"))

(defun +sidebar--add-todo (container text)
  (unless container (user-error "Todos cannot be added here"))
  (when (string-blank-p text) (user-error "Empty todo"))
  (+sidebar--with-todos
   (lambda () (+sidebar--insert-todo (concat "** TODO " (string-trim text)) container)) t))

(defun +sidebar--goto-todo (pos line)
  "Go to the todo LINE at POS, unless the file changed since it was read."
  (goto-char pos)
  (unless (equal line (buffer-substring-no-properties (point) (line-end-position)))
    (+sidebar--schedule)
    (user-error "The todo file changed; try again")))

(defun +sidebar--toggle-todo (pos line)
  (+sidebar--with-todos
   (lambda ()
     (+sidebar--goto-todo pos line)
     (looking-at "\\*\\* \\(TODO\\|DONE\\)")
     (replace-match (if (equal (match-string 1) "TODO") "DONE" "TODO") t t nil 1))
   t))

(defun +sidebar--cut-todo (pos line &optional container)
  "Remove a todo and its notes; with CONTAINER, move them there."
  (+sidebar--with-todos
   (lambda ()
     (+sidebar--goto-todo pos line)
     (let* ((end (save-excursion
                   (forward-line)
                   (if (re-search-forward "^\\*\\*? " nil t) (match-beginning 0) (point-max))))
            (text (buffer-substring-no-properties (point) end)))
       (delete-region (point) end)
       (when container (+sidebar--insert-todo text container))))
   t))

(defun +sidebar--retarget-todos (old new)
  "Give the todos of container OLD to container NEW."
  (when (file-exists-p +sidebar-todo-file)
    (+sidebar--with-todos
     (lambda ()
       (while (re-search-forward (+sidebar--todo-property old) nil t)
         (replace-match (prin1-to-string new) t t nil 1)
         (when (eq (car new) 'group)
           (save-excursion
             (re-search-backward "^\\* ")
             (when (looking-at (format "\\* \\(%s\\)$" (regexp-quote (cadr old))))
               (replace-match (cadr new) t t nil 1))))))
     t)))

;;; Tree

(defun +sidebar--issue-before-p (a b)
  "Non-nil when issue number A goes before B: by status, then newest."
  (let ((rank (lambda (n) (or (cl-position (plist-get (+sidebar--issue n) :status)
                                           +sidebar-statuses :key #'car :test #'equal)
                              ;; Outside the project: before the finished ones.
                              (1- (length +sidebar-statuses))))))
    (let ((ra (funcall rank a)) (rb (funcall rank b)))
      (if (= ra rb) (> a b) (< ra rb)))))

(defun +sidebar--visible-issues (linked)
  "Numbers of the issues to show given the LINKED ones, without ancestors."
  (delete-dups
   (append linked
           (seq-remove (lambda (n) (equal (plist-get (+sidebar--issue n) :state) "CLOSED"))
                       (plist-get +sidebar--state :pins))
           (cl-loop for (number . issue) in (plist-get +sidebar--state :issues)
                    when (and (plist-get issue :mine)
                              (equal (plist-get issue :state) "OPEN")
                              (not (member (plist-get issue :status)
                                           +sidebar-hidden-statuses)))
                    collect number))))

(defun +sidebar--place-workspaces (workspaces)
  "Return ((CONTAINER . WORKSPACE-NODES)...)."
  (let (placed)
    (dolist (ws workspaces)
      (let* ((name (plist-get ws :name))
             (tabs (mapcar (lambda (tab)
                             (cons (+sidebar--tab-container ws (plist-get tab :key)) tab))
                           (plist-get ws :tabs))))
        (dolist (container (delete-dups (cons (+sidebar--ws-container ws)
                                              (mapcar #'car tabs))))
          (push (list :type 'ws :id (list 'ws name container) :container container :ws ws
                      :children
                      (cl-loop for (place . tab) in tabs
                               when (equal place container)
                               collect (list :type 'tab :id (list 'tab name (plist-get tab :key))
                                             :container container :ws ws :tab tab)))
                (alist-get container placed nil nil #'equal)))))
    (dolist (entry placed placed)
      (setcdr entry (nreverse (cdr entry))))))

(defun +sidebar--tree (workspaces)
  "Nodes of the sidebar: what is in no issue or group, issues, groups."
  (let* ((placed (+sidebar--place-workspaces workspaces))
         (todos (+sidebar--read-todos))
         (visible (+sidebar--visible-issues
                   (append (cl-loop for (container) in placed
                                    when (eq (car container) 'issue) collect (cadr container))
                           (+sidebar--todo-issues todos))))
         (shown (copy-sequence visible))
         roots)
    (dolist (n visible)
      (while (setq n (plist-get (+sidebar--issue n) :parent))
        (cl-pushnew n shown)))
    (setq shown (sort shown #'+sidebar--issue-before-p)
          roots (seq-remove (lambda (n) (plist-get (+sidebar--issue n) :parent)) shown))
    (cl-labels
        ((in (container)
           (append (todo-nodes container nil) (todo-nodes container t)
                   (alist-get container placed nil nil #'equal)))
         (todo-nodes (container done)
           (cl-loop for (place . todo) in todos
                    when (and (equal place container) (eq done (plist-get todo :done)))
                    collect (list :type 'todo :container container :todo todo
                                  :id (list 'todo (plist-get todo :pos) (plist-get todo :line)))))
         (hoist (nodes)
           ;; A lone workspace gives its place to its buffers; without any it
           ;; stays, or the issue would not show it.
           (let ((ws (seq-filter (lambda (node) (eq (plist-get node :type) 'ws)) nodes)))
             (if (and (length= ws 1) (plist-get (car ws) :children))
                 (append (remq (car ws) nodes) (plist-get (car ws) :children))
               nodes)))
         (issue-node (n)
           (let ((id (list 'issue n)))
             (list :type 'issue :id id :container id :issue (+sidebar--issue n)
                   :dim (not (memq n visible))
                   :children
                   (append
                    (mapcar (lambda (pr)
                              (list :type 'pr :container id :pr pr
                                    :id (list 'pr (plist-get pr :repo) (plist-get pr :number))))
                            (plist-get (+sidebar--issue n) :prs))
                    (hoist (in id))
                    (cl-loop for sub in shown
                             when (eql n (plist-get (+sidebar--issue sub) :parent))
                             collect (issue-node sub))))))
         (roots-in (group)
           (cl-loop for n in roots
                    when (equal group (+sidebar--issue-group n)) collect (issue-node n))))
      (append (list (list :type 'loose :id '(loose) :container '(loose)
                          :children (in '(loose)))
                    ;; For an issue, (loose) means no group.
                    (list :type 'tasks :id '(tasks) :container '(loose)
                          :children (roots-in nil)))
              (mapcar (lambda (name)
                        (let ((id (list 'group name)))
                          (list :type 'group :id id :container id
                                :children (append (roots-in name) (in id)))))
                      (plist-get +sidebar--state :groups))))))

;;; Refresh

(defun +sidebar--linked-issues (workspaces)
  "Issue numbers holding any of WORKSPACES, their buffers or an open todo."
  (delete-dups
   (append
    (cl-loop for container in (append (mapcar #'+sidebar--ws-container workspaces)
                                      (mapcar #'cdr (plist-get +sidebar--state :ws-links))
                                      (mapcar #'cdr (plist-get +sidebar--state :tab-links)))
             when (eq (car container) 'issue) collect (cadr container))
    (+sidebar--todo-issues (+sidebar--read-todos)))))

(defun +sidebar--wanted-numbers (workspaces)
  "Issue and PR numbers to ask GitHub for, besides my open issues."
  (delete-dups
   (append (+sidebar--linked-issues workspaces)
           (plist-get +sidebar--state :pins)
           (mapcar #'car (plist-get +sidebar--state :issue-groups))
           (delq nil (mapcar (lambda (ws) (+sidebar--branch-number (plist-get ws :branch)))
                             workspaces)))))

(defun +sidebar--absorb (parsed workspaces)
  "Store PARSED GitHub data; forget finished issues that hold nothing."
  (setf (plist-get +sidebar--state :issues) (plist-get parsed :issues)
        (plist-get +sidebar--state :refs) (plist-get parsed :refs))
  (let* ((linked (+sidebar--linked-issues workspaces))
         (finished-p (lambda (n) (and (equal (plist-get (+sidebar--issue n) :state) "CLOSED")
                                      (not (memq n linked))))))
    (setf (plist-get +sidebar--state :pins)
          (seq-remove finished-p
                      ;; A PR number becomes its issue; an unknown one goes away.
                      (delq nil (mapcar (lambda (n) (alist-get n (plist-get parsed :refs) n))
                                        (plist-get +sidebar--state :pins))))
          (plist-get +sidebar--state :issue-groups)
          (seq-remove (lambda (member) (funcall finished-p (car member)))
                      (plist-get +sidebar--state :issue-groups)))))

;;; Git

(defun +sidebar--git-info (root)
  "(REPOSITORY . BRANCH) checked out in ROOT, a short SHA when detached, or nil."
  (when-let* ((dotgit (expand-file-name ".git" root))
              (gitdir (cond ((file-directory-p dotgit) dotgit)
                            ;; Worktrees and submodules have a .git file.
                            ((file-regular-p dotgit)
                             (with-temp-buffer
                               (insert-file-contents dotgit)
                               (when (re-search-forward "^gitdir: \\(.+\\)$" nil t)
                                 (expand-file-name (match-string 1) root))))))
              (head (expand-file-name "HEAD" gitdir))
              ((file-readable-p head)))
    (cons (file-name-nondirectory
           (string-remove-suffix
            "/.git" (replace-regexp-in-string "/worktrees/[^/]+/?\\'" "" gitdir)))
          (with-temp-buffer
            (insert-file-contents head)
            (if (re-search-forward "^ref: refs/heads/\\(.+\\)$" nil t)
                (match-string 1)
              (buffer-substring 1 (min 8 (point-max))))))))

;;; Rendering

(defvar +sidebar--claude-icons
  '((blocked "nf-md-alert_circle"   font-lock-keyword-face)
    (error   "nf-md-close_circle"   error)
    (done    "nf-md-check_circle"   success)
    (working "nf-md-progress_clock" font-lock-function-name-face)
    (idle    "nf-md-sleep"          shadow))
  "Claude Code session states as (STATE ICON FACE), most urgent first.")

(defun +sidebar--icon (icon face)
  ;; nerd-icons sets `font-lock-face', which any `face' on the row hides.
  (let ((glyph (nerd-icons-mdicon icon :face face)))
    (propertize glyph 'face (or (get-text-property 0 'font-lock-face glyph) face))))

(defun +sidebar--urgent-state (node)
  "Most urgent Claude Code session state under NODE, or nil."
  (let (states)
    (cl-labels ((walk (n)
                  (push (plist-get (plist-get n :tab) :claude) states)
                  (mapc #'walk (plist-get n :children))))
      (walk node))
    (cl-some (lambda (entry) (car (memq (car entry) states))) +sidebar--claude-icons)))

(defun +sidebar--collapsed-p (id)
  (member id (plist-get +sidebar--state :collapsed)))

(defun +sidebar--toggle (id)
  (let ((collapsed (plist-get +sidebar--state :collapsed)))
    (setf (plist-get +sidebar--state :collapsed)
          (if (member id collapsed) (remove id collapsed) (cons id collapsed)))))

(defun +sidebar--label (node)
  "(ICON . TEXT) of NODE, with their faces. ICON may be nil."
  (pcase (plist-get node :type)
    ('issue
     (let* ((issue (plist-get node :issue))
            (look (or (alist-get (plist-get issue :status) +sidebar-statuses nil nil #'equal)
                      '("nf-md-circle_small" shadow))))
       (cons (+sidebar--icon (car look) (cadr look))
             (propertize (or (plist-get issue :title) "")
                         'face (if (plist-get node :dim) 'shadow 'bold)))))
    ('ws
     (let* ((ws (plist-get node :ws))
            (face (if (plist-get ws :current) 'font-lock-keyword-face 'bold)))
       (cons (+sidebar--icon (if (plist-get ws :current) "nf-md-folder_open" "nf-md-folder") face)
             (propertize (plist-get ws :name) 'face face))))
    ('tab
     (let* ((tab (plist-get node :tab))
            (icon (alist-get (plist-get tab :claude) +sidebar--claude-icons)))
       (cons (and icon (+sidebar--icon (car icon) (cadr icon)))
             (propertize (plist-get tab :label)
                         'face (if (plist-get tab :current) 'highlight 'default)))))
    ('todo
     (let* ((todo (plist-get node :todo))
            (done (plist-get todo :done)))
       (cons (+sidebar--icon (if done "nf-md-checkbox_marked_outline" "nf-md-checkbox_blank_outline")
                             (if done 'shadow 'default))
             (propertize (plist-get todo :text) 'face (if done 'shadow 'default)))))
    ('group (cons nil (propertize (upcase (cadr (plist-get node :id))) 'face 'bold)))
    ('loose (cons nil (propertize "NÃO ORGANIZADOS" 'face 'shadow)))
    ('tasks (cons nil (propertize "TASKS" 'face 'bold)))))

(defun +sidebar--pr-label (node)
  (let* ((pr (plist-get node :pr))
         (face (pcase (plist-get pr :state)
                 ("OPEN" 'success) ("MERGED" 'font-lock-keyword-face) (_ 'shadow)))
         (icon (if (and (plist-get pr :approved) (equal (plist-get pr :state) "OPEN"))
                   "nf-md-rocket_launch"
                 "nf-md-source_pull")))
    (propertize (concat (+sidebar--icon icon face) " "
                        (propertize (format "#%d" (plist-get pr :number)) 'face face))
                '+sidebar-pr node 'mouse-face 'highlight 'help-echo (+sidebar--help node))))

(defun +sidebar--truncate (text width)
  (truncate-string-to-width text (max 1 width) nil nil "…"))

(defun +sidebar--wrap (text width)
  "Lines of TEXT, at most WIDTH wide, broken between words when possible."
  (let ((width (max 1 width)) lines)
    (while (> (string-width text) width)
      (let* ((head (length (truncate-string-to-width text width)))
             (space (string-match-p " [^ ]*\\'" (substring text 0 (1+ head))))
             (end (if (and space (> space 0)) space (max 1 head))))
        (push (string-trim-right (substring text 0 end)) lines)
        (setq text (string-trim-left (substring text end)))))
    (nreverse (cons text lines))))

(defun +sidebar--columns (text)
  "Columns TEXT takes on display; `string-width' counts an icon as one."
  (ceiling (string-pixel-width text) (frame-char-width)))

(defun +sidebar--details (node width)
  "Lines under the label of NODE, at most WIDTH columns wide."
  (pcase (plist-get node :type)
    ('issue
     (let ((parts (append (list (propertize (format "#%d" (cadr (plist-get node :id)))
                                            'face 'font-lock-comment-face))
                          (when-let* ((status (plist-get (plist-get node :issue) :status)))
                            (list (propertize status 'face 'font-lock-comment-face)))
                          (mapcar #'+sidebar--pr-label
                                  (seq-filter #'+sidebar--pr-p (plist-get node :children)))))
           line lines)
       (dolist (part parts)
         (if (and line (<= (+ (+sidebar--columns line) 3 (+sidebar--columns part)) width))
             (setq line (concat line (propertize " · " 'face 'font-lock-comment-face) part))
           (when line (push line lines))
           (setq line part)))
       (nreverse (cons line lines))))))

(defun +sidebar--info (node room)
  "Text beside the label of NODE, at most ROOM columns wide, or nil."
  (when-let* (((eq (plist-get node :type) 'ws))
              ((>= room 8))
              (ws (plist-get node :ws))
              (branch (plist-get ws :branch)))
    (propertize (+sidebar--truncate (format "%s · %s" (plist-get ws :repo) branch) room)
                'face 'font-lock-comment-face)))

(defun +sidebar--help (node)
  (pcase (plist-get node :type)
    ('issue (format "#%d %s\n%s" (cadr (plist-get node :id))
                    (or (plist-get (plist-get node :issue) :title) "")
                    (or (plist-get (plist-get node :issue) :status) "Fora do projeto")))
    ('pr (format "%s\n%s" (plist-get (plist-get node :pr) :title)
                 (plist-get (plist-get node :pr) :state)))
    ('tab (plist-get (plist-get node :tab) :label))
    ('todo (plist-get (plist-get node :todo) :text))))

(defface +sidebar-guide '((t :inherit shadow :inverse-video t))
  "Vertical guides. Inverse, so that the highlight of the current line, which
replaces the background, does not hide them.")

(defun +sidebar--pr-p (node) (eq (plist-get node :type) 'pr))

(defun +sidebar--width ()
  (if-let* ((window (get-buffer-window +sidebar-buffer-name t)))
      (window-body-width window)
    +sidebar-width))

(defun +sidebar--to (column)
  "Space up to COLUMN, whatever the width of the icons before it."
  (propertize " " 'display `(space :align-to ,column)))

(defun +sidebar--guides (depth)
  "Vertical guides under the arrows of DEPTH levels."
  (mapconcat (lambda (level)
               (concat (+sidebar--to (+ (* 2 level) 0.5))
                       ;; A 1px space: unlike the character, it also fills `line-spacing'.
                       (propertize "│" 'display '(space :width (1)) 'face '+sidebar-guide)
                       (+sidebar--to (* 2 (1+ level)))))
             (number-sequence 0 (1- depth)) ""))

(defun +sidebar--insert (nodes depth)
  (dolist (node nodes)
    (let* ((type (plist-get node :type))
           (section (memq type '(group loose tasks)))
           ;; PRs are in the details of their issue.
           (children (seq-remove #'+sidebar--pr-p (plist-get node :children)))
           (collapsed (and children (+sidebar--collapsed-p (plist-get node :id))))
           (urgent (and collapsed (alist-get (+sidebar--urgent-state node)
                                             +sidebar--claude-icons)))
           (count (concat (cond (section (format " %d" (length children)))
                                (collapsed (format " (%d)" (length children))))
                          (and urgent (concat " " (+sidebar--icon (car urgent) (cadr urgent))))))
           ;; Icons are up to two columns wide.
           (start (+ (* 2 depth) (if section 2 5)))
           (width (- (+sidebar--width) start))
           (label (+sidebar--label node))
           (room (- width (+sidebar--columns count)))
           (lines (if (memq type '(issue tab todo))
                      (+sidebar--wrap (cdr label) room)
                    (list (+sidebar--truncate (cdr label) room))))
           (text (car lines))
           ;; Guides of the lines under the label.
           (under (+sidebar--guides (if (and children (not collapsed)) (1+ depth) depth)))
           (info (+sidebar--info node (- width (string-width text)
                                         (+sidebar--columns count) 2)))
           beg)
      (when (and (or (zerop depth) (eq type 'issue)) (not (bobp)))
        (let ((gap (concat (+sidebar--guides depth) "\n")))
          (unless (zerop depth)
            (add-face-text-property 0 (length gap) '(:height 0.5) nil gap))
          (insert gap)))
      (setq beg (point))
      (insert (+sidebar--guides depth)
              (if children
                  (propertize (if collapsed "▸" "▾") '+sidebar-arrow t 'face 'shadow)
                " ")
              (+sidebar--to (* 2 (1+ depth))))
      (unless section
        (insert (or (car label) " ") (+sidebar--to start)))
      (let ((help (+sidebar--help node))
            (rest lines))
        (while rest
          (insert (propertize (pop rest) 'mouse-face 'highlight 'help-echo help))
          (when rest
            (insert "\n" under (+sidebar--to start)))))
      (when section
        (insert " " (propertize (make-string (max 0 (- width (string-width text)
                                                       (+sidebar--columns count) 1))
                                             ?─)
                                'face 'shadow)))
      (add-face-text-property 0 (length count) 'shadow t count)
      (insert count (if info (concat "  " info) "") "\n")
      (dolist (line (+sidebar--details node width))
        (insert under (+sidebar--to start) line "\n"))
      (put-text-property beg (point) '+sidebar-node node)
      (unless collapsed
        (+sidebar--insert children (if section depth (1+ depth)))))))

(defun +sidebar--node-at (pos)
  (or (get-text-property pos '+sidebar-pr)
      (get-text-property pos '+sidebar-node)))

;;; Issue and PR contents

(defun +sidebar--branch-name (number title)
  (let ((slug (string-trim
               (replace-regexp-in-string
                "[^a-z0-9]+" "-"
                ;; Decomposed, an accent is a character of its own.
                (replace-regexp-in-string
                 "[^[:ascii:]]" "" (ucs-normalize-NFD-string (downcase (or title "")))))
               "-+" "-+")))
    (when (> (length slug) 45)
      (setq slug (replace-regexp-in-string "-[^-]*\\'" "" (substring slug 0 46))))
    (string-remove-suffix "-" (format "feat-%d-%s" number slug))))

(defconst +sidebar--issue-query "
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { issue(number: $number) {
    number titleHTML state author { login } bodyHTML
    comments(first: 100) { nodes { author { login } createdAt bodyHTML } } } } }")

(defun +sidebar--issue-html (json)
  "One HTML text from JSON, the answer to `+sidebar--issue-query'."
  (let-alist (let-alist (json-parse-string json :object-type 'alist :array-type 'list
                                           :null-object nil)
               .data.repository.issue)
    (concat (format "<h1>#%d %s</h1><p>%s · %s</p>%s"
                    .number .titleHTML .state (or .author.login "ghost") .bodyHTML)
            (mapconcat (lambda (comment)
                         (let-alist comment
                           (format "<hr><p><b>%s</b> · %s</p>%s" (or .author.login "ghost")
                                   (substring .createdAt 0 10) .bodyHTML)))
                       .comments.nodes ""))))

(defun +sidebar--insert-table (dom)
  "Render table DOM without a thead, for which shr nests two tables."
  (let ((rows (dom-by-tag dom 'tr)))
    (dolist (th (dom-by-tag dom 'th))
      (setcdr (cdr th) (list (append '(strong nil) (dom-children th)))))
    (shr-tag-table (list 'table nil (append '(tbody nil) rows)))))

(defun +sidebar--insert-html (html)
  "Insert HTML rendered for the width of the selected window."
  (require 'shr)
  (let ((dom (with-temp-buffer
               (insert html)
               (libxml-parse-html-region (point-min) (point-max))))
        (shr-use-colors nil)
        (shr-bullet "• ")
        (shr-hr-line ?─)
        (shr-table-vertical-line ?│)
        (shr-table-horizontal-line ?─)
        (shr-table-corner ?┼)
        (shr-external-rendering-functions
         `((input . ,(lambda (dom)
                       (shr-insert (if (assq 'checked (dom-attributes dom)) "☑ " "☐ "))))
           (summary . ,(lambda (dom)
                         (shr-ensure-paragraph)
                         (shr-insert "▾ ")
                         (shr-fontize-dom dom 'bold)
                         (shr-ensure-newline)))
           (table . +sidebar--insert-table)
           ;; Diagrams: only their source, not the parts GitHub's page fills in.
           (section . ,(lambda (dom)
                         (if (string-search "js-render" (or (dom-attr dom 'class) ""))
                             (mapc #'shr-descend (dom-by-tag dom 'pre))
                           (shr-generic dom))))
           (svg . ignore))))
    (shr-insert-document dom)))

(defun +sidebar--pr-files (lines)
  "Files of a PR from LINES, one JSON array per file."
  (mapcar (lambda (line)
            (cl-destructuring-bind (status path old additions deletions)
                (json-parse-string line :array-type 'list :null-object nil)
              (list :status status :path path :old-path old
                    :additions additions :deletions deletions)))
          (split-string lines "\n" t)))

(defun +sidebar--pr-sides (file)
  "(BASE-PATH . PR-PATH) of FILE; nil on the side where it does not exist."
  (let ((status (plist-get file :status)) (path (plist-get file :path)))
    (cons (unless (equal status "added") (or (plist-get file :old-path) path))
          (unless (equal status "removed") path))))

(defun +sidebar--content-endpoint (repo path ref)
  (format "repos/%s/contents/%s?ref=%s" repo
          (mapconcat #'url-hexify-string (split-string path "/") "/") ref))

;;; gh

(defun +sidebar--gh (args callback &optional partial)
  "Run gh with ARGS; call CALLBACK with its output.
With PARTIAL, also when gh fails after printing an answer: GraphQL reports one
unknown number as an error next to the data of the others."
  (let* ((default-directory (expand-file-name "~/"))
         (out (generate-new-buffer " *sidebar gh*"))
         (err (generate-new-buffer " *sidebar gh stderr*"))
         (process
          (make-process
           :name "sidebar-gh" :command (cons "gh" args) :noquery t
           :connection-type 'pipe :coding 'utf-8 :buffer out :stderr err
           :sentinel
           (lambda (process _)
             (unless (process-live-p process)
               (let ((text (with-current-buffer out (buffer-string)))
                     (problem (with-current-buffer err (string-trim (buffer-string)))))
                 (kill-buffer out)
                 (kill-buffer err)
                 (if (or (zerop (process-exit-status process))
                         (and partial (string-prefix-p "{" text)))
                     ;; Not in the sentinel, where prompts and quitting do not work.
                     (run-at-time 0 nil callback text)
                   (message "Sidebar: gh failed: %s" problem))))))))
    (set-process-sentinel (get-buffer-process err) #'ignore)
    process))

(defvar +sidebar--fetch-process nil)
(defvar +sidebar--requested nil
  "Numbers in the last request; one that failed waits for the next refresh.")

(defun +sidebar--fetch ()
  (when (and +sidebar-repo (not (process-live-p +sidebar--fetch-process)))
    (pcase-let ((`(,owner ,name) (split-string +sidebar-repo "/")))
      (setq +sidebar--requested (+sidebar--wanted-numbers (+sidebar--workspaces))
            +sidebar--fetch-process
            (+sidebar--gh
             (list "api" "graphql"
                   "-f" (concat "query=" (+sidebar--query +sidebar--requested))
                   "-f" (concat "owner=" owner) "-f" (concat "name=" name)
                   "-f" (format "q=repo:%s is:issue is:open assignee:@me" +sidebar-repo))
             (lambda (json)
               (+sidebar--absorb (+sidebar--parse json) (+sidebar--workspaces))
               (+sidebar--save)
               (+sidebar--render)
               (+sidebar--fetch-subissues))
             t))
      (+sidebar--fetch-reviews))))

(defun +sidebar--fetch-reviews ()
  (+sidebar--gh
   (list "api" "graphql" "-f" (concat "query=" +sidebar--reviews-query))
   (lambda (json)
     (setf (plist-get +sidebar--state :reviews) (+sidebar--parse-reviews json))
     (+sidebar--save)
     (+sidebar--render))
   t))

(defun +sidebar--fetch-subissues ()
  (when-let* ((roots (+sidebar--open-roots)))
    (pcase-let ((`(,owner ,name) (split-string +sidebar-repo "/")))
      (+sidebar--gh
       (list "api" "graphql"
             "-f" (concat "query=" (+sidebar--subissues-query roots))
             "-f" (concat "owner=" owner) "-f" (concat "name=" name))
       (lambda (json)
         (setf (plist-get +sidebar--state :subs) (+sidebar--parse-subissues json))
         (+sidebar--save)
         (+sidebar--render))
       t))))

(defun +sidebar--fetch-new-branches (workspaces)
  "Ask GitHub about branch numbers of WORKSPACES not seen before."
  (when (seq-some (lambda (ws)
                    (when-let* ((n (+sidebar--branch-number (plist-get ws :branch))))
                      (not (or (assq n (plist-get +sidebar--state :refs))
                               (memq n +sidebar--requested)))))
                  workspaces)
    (+sidebar--fetch)))

;;; Workspaces

(defvar +sidebar--exiting nil
  "Non-nil while Emacs exits: buffers killed then keep their links.")
(defvar-local +sidebar--last-key nil)

(defun +sidebar--key (buf)
  "Key of BUF in :tab-links. Its links follow it when it is renamed."
  (with-current-buffer buf
    (let ((key (or buffer-file-name (buffer-name))))
      (when (and +sidebar--last-key (not (equal +sidebar--last-key key)))
        (+sidebar--rename-tab +sidebar--last-key key)
        (+sidebar--save))
      (setq +sidebar--last-key key))))

(defun +sidebar--claude-p (b)
  (and (fboundp 'claude-code-ide--session-buffer-p)
       (claude-code-ide--session-buffer-p b)))

(defun +sidebar--tab (b current)
  "Description of buffer B; CURRENT is the buffer on display."
  (let ((claude (+sidebar--claude-p b)))
    (list :key (+sidebar--key b) :buffer b :current (eq b current)
          ;; Claude Code reports its state through OSC 7501, which
          ;; ghostel keeps as program status records.
          :claude (and claude
                       (or (and (fboundp 'ghostel-status-buffer-state)
                                (ghostel-status-buffer-state
                                 b '(blocked error done working idle)))
                           'idle))
          :label (if (not claude)
                     (buffer-name b)
                   (let ((title (and (boundp 'ghostel-title)
                                     (buffer-local-value 'ghostel-title b))))
                     (if (and title (not (string-empty-p title)))
                         title
                       (claude-code-ide--session-display-name
                        (claude-code-ide--buffer-session b))))))))

(defun +sidebar--root (name)
  "Project directory of workspace NAME, or nil."
  (when-let* ((persp (+workspace-get name t))
              (dir (or (persp-parameter '+workspace-project persp)
                       ;; Workspaces recycled from "main" lack the parameter.
                       (cl-some (lambda (b)
                                  (and (doom-real-buffer-p b)
                                       (doom-project-root
                                        (buffer-local-value 'default-directory b))))
                                (+workspace-buffer-list persp)))))
    (file-name-as-directory (file-truename dir))))

(defun +sidebar--main-window ()
  "Most recently used window that is not a side window."
  (car (sort (seq-remove (lambda (w) (window-parameter w 'window-side))
                         (window-list nil 'no-minibuf))
             (lambda (a b) (> (window-use-time a) (window-use-time b))))))

(defun +sidebar--workspaces ()
  (let ((current (+workspace-current-name))
        (shown (window-buffer (+sidebar--main-window))))
    (mapcar
     (lambda (name)
       (let* ((current-p (equal name current))
              (root (+sidebar--root name))
              (git (and root (+sidebar--git-info root)))
              (bufs (seq-filter #'doom-real-buffer-p
                                (+workspace-buffer-list (+workspace-get name)))))
         (list :name name :current current-p :root root
               :repo (car git) :branch (cdr git)
               ;; Claude sessions first, then the other buffers.
               :tabs (mapcar (lambda (b) (+sidebar--tab b (and current-p shown)))
                             (append (seq-filter #'+sidebar--claude-p bufs)
                                     (seq-remove #'+sidebar--claude-p bufs))))))
     (+workspace-list-names))))

;;; Sidebar buffer

(defvar +sidebar-buffer-name "*Workspaces*")
(defvar +sidebar-width 46 "Columns of text.")
(defvar +sidebar--timer nil)
(defvar +sidebar--fetch-timer nil)

(defun +sidebar--bind (map &rest bindings)
  "Bind KEY COMMAND pairs in MAP, over evil's own keys too."
  (cl-loop for (key command) on bindings by #'cddr
           do (define-key map (kbd key) command))
  (with-eval-after-load 'evil
    (cl-loop for (key command) on bindings by #'cddr
             do (evil-define-key* '(normal motion) map (kbd key) command))))

(defun +sidebar/home ()
  "Open the dashboard in the main window."
  (interactive)
  (+sidebar--open '(:id (dashboard))))

(defun +sidebar/magit ()
  "Open the Magit status of the main window's project."
  (interactive)
  (select-window (+sidebar--main-window))
  (call-interactively #'magit-status))

(defface +sidebar-header-icon '((t :weight light))
  "Icons of the header line. No background, or they would not match it.")

(defun +sidebar--button (text help command)
  "TEXT that runs COMMAND in the sidebar when clicked in its header line."
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1]
      (lambda (event)
        (interactive "e")
        ;; The click does not select the window; the commands read its point.
        (with-selected-window (posn-window (event-start event))
          (call-interactively command))))
    (propertize text 'mouse-face 'highlight 'help-echo help 'keymap map)))

(defun +sidebar--header ()
  "Buttons in the header line, so that they do not scroll away."
  (concat
   (+sidebar--button (concat "  " (+sidebar--icon "nf-md-view_dashboard" '+sidebar-header-icon) "  Home  ")
                     "Dashboard" #'+sidebar/home)
   (propertize " " 'display '(space :align-to (- right 23)))
   (mapconcat (pcase-lambda (`(,icon ,help ,command))
                (+sidebar--button (concat " " (+sidebar--icon icon '+sidebar-header-icon) " ") help command))
              '(("nf-md-refresh" "Refresh from GitHub" +sidebar/refresh)
                ("nf-md-plus_circle_outline" "Add issue" +sidebar/issue-add)
                ("nf-md-folder_plus_outline" "New group" +sidebar/group-add)
                ("nf-md-playlist_plus" "New todo" +sidebar/todo-add)
                ("nf-md-git" "Magit status" +sidebar/magit))
              " ")))

(define-derived-mode +sidebar-view-mode special-mode "Sidebar"
  (setq-local revert-buffer-function #'+sidebar--render
              mode-line-format nil
              line-spacing 0.2
              truncate-lines t
              header-line-format '(:eval (+sidebar--header)))
  (face-remap-add-relative 'header-line '(:box (:line-width (1 . 10) :style flat-button)))
  (add-hook 'window-size-change-functions #'+sidebar--schedule nil t))

(defun +sidebar--place (pos)
  "(LINE . COLUMN) of POS: unlike POS, right also after text above it changes."
  (save-excursion
    (goto-char pos)
    (cons (line-number-at-pos) (- pos (line-beginning-position)))))

(defun +sidebar--position (place)
  (save-excursion
    (goto-char (point-min))
    (forward-line (1- (car place)))
    (min (+ (point) (cdr place)) (line-end-position))))

(defvar +sidebar-render-hook nil
  "Functions run after the sidebar is drawn again.")

(defun +sidebar--render (&rest _)
  (when-let* ((sb (get-buffer +sidebar-buffer-name)))
    (let ((workspaces (+sidebar--workspaces)))
      (with-current-buffer sb
        (let ((inhibit-read-only t)
              (place (+sidebar--place (point)))
              (views (mapcar (lambda (w)
                               (list w (+sidebar--place (window-start w))
                                     (+sidebar--place (window-point w))
                                     (window-vscroll w t)))
                             (get-buffer-window-list sb nil t))))
          (erase-buffer)
          (+sidebar--insert (+sidebar--tree workspaces) 0)
          (goto-char (+sidebar--position place))
          (pcase-dolist (`(,w ,start ,point ,vscroll) views)
            (set-window-start w (+sidebar--position start) t)
            (set-window-point w (+sidebar--position point))
            (set-window-vscroll w vscroll t t))))
      (+sidebar--fetch-new-branches workspaces)
      (run-hooks '+sidebar-render-hook))))

(defun +sidebar--schedule (&rest _)
  (when (timerp +sidebar--timer) (cancel-timer +sidebar--timer))
  (setq +sidebar--timer (run-with-idle-timer 0.15 nil #'+sidebar--render)))

(defun +sidebar--show (&rest _)
  (let ((sb (get-buffer-create +sidebar-buffer-name)))
    (with-current-buffer sb
      (unless (derived-mode-p '+sidebar-view-mode) (+sidebar-view-mode)))
    (+sidebar--render)
    (unless (get-buffer-window sb)
      (display-buffer-in-side-window
       sb `((side . left) (slot . 0)
            (window-width . (body-columns . ,+sidebar-width))
            (preserve-size . (t . nil))
            (window-parameters . ((no-delete-other-windows . t)
                                  (no-other-window . t))))))))

(defun +sidebar--on-activate (&rest _)
  ;; persp-mode restores each workspace's own window layout, which
  ;; drops the side window; put it back after the switch. Not on a
  ;; timer: one firing inside the `SPC p p' file prompt is undone when
  ;; the minibuffer exits (`read-minibuffer-restore-windows').
  (+sidebar--show))

(defun +sidebar--on-rename (_persp old new)
  (+sidebar--rename-workspace old new)
  (+sidebar--save)
  (+sidebar--schedule))

(defun +sidebar--on-workspace-kill (persp)
  (unless +sidebar--exiting
    (+sidebar--forget-workspace (safe-persp-name persp))
    (+sidebar--save)))

(defun +sidebar--on-buffer-kill ()
  (unless +sidebar--exiting
    (let ((links (plist-get +sidebar--state :tab-links)))
      (+sidebar--forget-tab (or buffer-file-name (buffer-name)))
      (unless (equal links (plist-get +sidebar--state :tab-links))
        (+sidebar--save)))))

(defun +sidebar--on-exit () (setq +sidebar--exiting t))

(defconst +sidebar--hooks
  '((persp-activated-functions   . +sidebar--on-activate)
    (persp-renamed-functions     . +sidebar--on-rename)
    (persp-before-kill-functions . +sidebar--on-workspace-kill)
    (kill-buffer-hook            . +sidebar--on-buffer-kill)
    (buffer-list-update-hook     . +sidebar--schedule)
    ;; For the todo file.
    (after-save-hook             . +sidebar--schedule)))

(define-minor-mode +sidebar-mode
  "Sidebar listing issues, their workspaces and their buffers."
  :global t
  (when (timerp +sidebar--fetch-timer) (cancel-timer +sidebar--fetch-timer))
  (if +sidebar-mode
      (progn
        (+sidebar--load)
        (pcase-dolist (`(,hook . ,fn) +sidebar--hooks) (add-hook hook fn))
        ;; Before the hooks that kill the Claude buffers on exit.
        (add-hook 'kill-emacs-hook #'+sidebar--on-exit -95)
        (+sidebar--show)
        (setq +sidebar--fetch-timer (run-with-timer 0 300 #'+sidebar--fetch)))
    (pcase-dolist (`(,hook . ,fn) +sidebar--hooks) (remove-hook hook fn))
    (when-let* ((w (get-buffer-window +sidebar-buffer-name)))
      (delete-window w))))

;; Claude Code state and title changes do not touch the buffer list.
(with-eval-after-load 'ghostel
  (add-hook 'ghostel-program-status-functions #'+sidebar--schedule)
  (advice-add 'ghostel--update-title :after #'+sidebar--schedule))

(defun +sidebar/toggle ()
  "Turn the sidebar off when visible, otherwise show it."
  (interactive)
  (if (and +sidebar-mode (not (get-buffer-window +sidebar-buffer-name)))
      (+sidebar--show)
    (+sidebar-mode 'toggle)))

(defun +sidebar--path (nodes found-p)
  "Nodes from one of NODES down to the first one that satisfies FOUND-P."
  (cl-some (lambda (node)
             (if (funcall found-p node)
                 (list node)
               (when-let* ((path (+sidebar--path (plist-get node :children) found-p)))
                 (cons node path))))
           nodes))

(defun +sidebar--goto-current ()
  "Go to the line of what is open in the main window.
In a collapsed node, go to the nearest line that shows."
  (let* ((tree (+sidebar--tree (+sidebar--workspaces)))
         (buffer (window-buffer (+sidebar--main-window)))
         (id (cond ((string-match "\\`\\*issue #\\([0-9]+\\)\\*" (buffer-name buffer))
                    (list 'issue (string-to-number (match-string 1 (buffer-name buffer)))))
                   ((when-let* ((pr (buffer-local-value '+sidebar--pr buffer)))
                      (list 'pr (plist-get pr :repo) (plist-get pr :number))))))
         (path (if id
                   (+sidebar--path tree (lambda (node) (equal id (plist-get node :id))))
                 (+sidebar--path tree (lambda (node)
                                        (plist-get (plist-get node :tab) :current))))))
    (cl-loop for node in (reverse path)
             for pos = (cl-loop for pos from (point-min) below (point-max)
                                when (equal (plist-get (+sidebar--node-at pos) :id)
                                            (plist-get node :id))
                                return pos)
             when pos return (goto-char pos))))

(defun +sidebar/focus ()
  "Select the sidebar window, to use its keys."
  (interactive)
  (unless +sidebar-mode (+sidebar-mode +1))
  (+sidebar--show)
  (select-window (get-buffer-window +sidebar-buffer-name))
  (+sidebar--goto-current))

;;; Commands

(defun +sidebar--current-node ()
  (or (+sidebar--node-at (point)) (user-error "No item here")))

(defun +sidebar--changed ()
  (+sidebar--save)
  (+sidebar--render))

(defun +sidebar--open (node)
  (pcase (plist-get node :id)
    ('(dashboard)
     (select-window (+sidebar--main-window))
     (+dashboard/open (selected-frame)))
    (`(issue ,number) (+sidebar--open-issue number))
    (`(pr ,repo ,number) (+sidebar--open-pr repo number))
    (`(ws ,name . ,_)
     (select-window (+sidebar--main-window))
     (+workspace-switch name)
     (+sidebar--show))
    (`(tab ,name ,_)
     (select-window (+sidebar--main-window))
     (unless (equal name (+workspace-current-name))
       (+workspace-switch name)
       (select-window (+sidebar--main-window)))
     (switch-to-buffer (plist-get (plist-get node :tab) :buffer)))
    (`(todo ,pos ,line)
     (select-window (+sidebar--main-window))
     (find-file +sidebar-todo-file)
     (widen)
     (+sidebar--goto-todo pos line)
     (org-fold-show-context)
     (org-fold-show-entry))
    (id (+sidebar--toggle id)
        (+sidebar--changed))))

(defun +sidebar/open ()
  (interactive)
  (+sidebar--open (+sidebar--current-node)))

(defun +sidebar/fold ()
  "Collapse or expand the item at point."
  (interactive)
  (+sidebar--toggle (plist-get (+sidebar--current-node) :id))
  (+sidebar--changed))

(defun +sidebar--move-node (node container)
  (+sidebar--move (plist-get node :id) container (+sidebar--workspaces))
  (+sidebar--changed)
  (message "Moved to %s" (pcase container
                           (`(issue ,n) (format "#%d" n))
                           (`(group ,name) name)
                           (_ (if (eq (plist-get node :type) 'issue)
                                  "Tasks" "Não organizados")))))

(defun +sidebar--destinations (node)
  "Places NODE can move to, as (LABEL . CONTAINER)."
  (let (issues)
    (unless (eq (plist-get node :type) 'issue)
      (cl-labels ((walk (n)
                    (when (eq (plist-get n :type) 'issue)
                      (push (cons (format "#%d %s" (cadr (plist-get n :id))
                                          (or (plist-get (plist-get n :issue) :title) ""))
                                  (plist-get n :id))
                            issues))
                    (mapc #'walk (plist-get n :children))))
        (mapc #'walk (+sidebar--tree (+sidebar--workspaces)))))
    (append (nreverse issues)
            (mapcar (lambda (name) (cons name (list 'group name)))
                    (plist-get +sidebar--state :groups))
            (list (cons (if (eq (plist-get node :type) 'issue) "Tasks" "Não organizados")
                        '(loose))))))

(defun +sidebar/move ()
  "Move the item at point to an issue or a group."
  (interactive)
  (let* ((node (+sidebar--current-node))
         (places (+sidebar--destinations node)))
    (+sidebar--move-node
     node (cdr (assoc (completing-read "Move to: " places nil t) places)))))

(defun +sidebar/mouse (event)
  "Open the clicked item, or move the dragged one to where it was dropped."
  (interactive "e")
  (let ((start (event-start event)) (end (event-end event)))
    (when (eq (posn-window start) (posn-window end))
      (with-current-buffer (window-buffer (posn-window start))
        (let ((from (+sidebar--node-at (posn-point start)))
              (to (+sidebar--node-at (posn-point end))))
          (cond ((not (and from to)))
                ((not (equal (plist-get from :id) (plist-get to :id)))
                 (+sidebar--move-node from (plist-get to :container)))
                ((get-text-property (posn-point start) '+sidebar-arrow)
                 (+sidebar--toggle (plist-get from :id))
                 (+sidebar--changed))
                (t (+sidebar--open from))))))))

(defun +sidebar/group-add (name)
  (interactive "sNew group: ")
  (+sidebar--group-add name)
  (+sidebar--changed))

(defun +sidebar/group-rename ()
  (interactive)
  (pcase (plist-get (+sidebar--current-node) :id)
    (`(group ,name)
     (+sidebar--group-rename name (read-string "Rename group: " name))
     (+sidebar--changed))
    (_ (user-error "Not a group"))))

(defun +sidebar/todo-add ()
  "Add a todo to the issue or group holding the item at point."
  (interactive)
  (let ((container (or (plist-get (+sidebar--current-node) :container)
                       (user-error "Todos cannot be added here"))))
    (+sidebar--add-todo container (read-string "New todo: "))
    (+sidebar--changed)))

(defun +sidebar/todo-toggle ()
  "Mark the todo at point as done, or as open again."
  (interactive)
  (pcase (plist-get (+sidebar--current-node) :id)
    (`(todo ,pos ,line) (+sidebar--toggle-todo pos line))
    (_ (user-error "Not a todo")))
  (+sidebar--changed))

(defun +sidebar/delete ()
  "Delete the group or todo at point, or stop showing an issue added by number."
  (interactive)
  (pcase (plist-get (+sidebar--current-node) :id)
    (`(group ,name)
     (when (y-or-n-p (format "Delete group %s? Its items stay in the sidebar. " name))
       (+sidebar--group-delete name)))
    (`(todo ,pos ,line)
     (when (y-or-n-p (format "Delete \"%s\" and its notes? " (substring line 3)))
       (+sidebar--cut-todo pos line)))
    ((and `(issue ,number) (guard (memq number (plist-get +sidebar--state :pins))))
     (setf (plist-get +sidebar--state :pins)
           (remq number (plist-get +sidebar--state :pins))))
    (_ (user-error "Only groups, todos and issues added by number can be removed")))
  (+sidebar--changed))

(defun +sidebar/issue-add (number)
  "Show issue NUMBER, also when it is not assigned to me."
  (interactive "nIssue number: ")
  (cl-pushnew number (plist-get +sidebar--state :pins))
  (+sidebar--changed)
  (+sidebar--fetch))

(defun +sidebar/refresh ()
  "Fetch the issues from GitHub again."
  (interactive)
  (unless +sidebar-repo
    (user-error "Set +sidebar-repo and +sidebar-project in local.el"))
  (+sidebar--fetch))

(defun +sidebar/browse ()
  "Open the issue or PR at point in the browser."
  (interactive)
  (let ((node (+sidebar--current-node)))
    (browse-url (or (plist-get (or (plist-get node :issue) (plist-get node :pr)) :url)
                    (user-error "Not an issue or a PR")))))

(defun +sidebar--repository-for (number)
  "Main checkout for a new worktree of issue NUMBER; asks unless its workspaces tell."
  (let ((roots (delete-dups
                (cl-loop for ws in (+sidebar--workspaces)
                         when (and (plist-get ws :root)
                                   (equal (+sidebar--ws-container ws) (list 'issue number)))
                         collect (file-name-as-directory
                                  (+worktree--main-checkout (plist-get ws :root)))))))
    (if (length= roots 1)
        (car roots)
      (expand-file-name
       (completing-read "Repository: "
                        (or roots
                            (seq-remove (lambda (dir) (string-search "/worktrees/" dir))
                                        projectile-known-projects))
                        nil t)))))

(defun +sidebar/worktree ()
  "Create a worktree for the issue at point and start Claude Code in it."
  (interactive)
  (let* ((node (+sidebar--current-node))
         (number (pcase (plist-get node :id)
                   (`(issue ,n) n)
                   (_ (user-error "Not an issue"))))
         (repository (+sidebar--repository-for number))
         (branch (read-string "Branch: " (+sidebar--branch-name
                                          number (plist-get (plist-get node :issue) :title)))))
    (require 'magit)
    (select-window (+sidebar--main-window))
    (let ((default-directory repository))
      (+worktree/new branch))
    (+sidebar--move (list 'ws (+workspace-current-name)) (list 'issue number))
    (+sidebar--changed)))

(defun +sidebar--claude-prompt (number extra)
  "First message of the Claude session for issue NUMBER, followed by EXTRA."
  (let ((extra (string-trim extra)))
    (concat (format "Issue #%d" number)
            (unless (string-empty-p extra) (concat ": " extra)))))

(defconst +sidebar--claude-marker "SIDEBAR_PROMPT"
  "Stands for the prompt in the command line of `claude-code-ide', whose parser
cuts an argument at ; | and &, quoted or not.")

(defun +sidebar--claude-flags (flags)
  "CLI FLAGS followed by the marker of the first message."
  (string-trim-left (concat flags " " +sidebar--claude-marker)))

(defun +sidebar--claude-args (args prompt)
  "Parsed command line ARGS with PROMPT in place of the marker."
  (mapcar (lambda (arg) (if (equal arg +sidebar--claude-marker) prompt arg)) args))

(defun +sidebar--issue-workspace (number)
  "Switch to a workspace for issue NUMBER and return its directory.
Without a linked workspace, asks for the repository and opens its workspace."
  (let* ((workspaces (seq-filter (lambda (ws) (plist-get ws :root))
                                 (+sidebar--workspaces)))
         (linked (seq-filter (lambda (ws)
                               (equal (+sidebar--ws-container ws) (list 'issue number)))
                             workspaces))
         (ws (cond ((length= linked 1) (car linked))
                   (linked
                    (let ((name (completing-read
                                 "Workspace: "
                                 (mapcar (lambda (ws) (plist-get ws :name)) linked)
                                 nil t)))
                      (seq-find (lambda (ws) (equal name (plist-get ws :name))) linked)))))
         (dir (if ws
                  (plist-get ws :root)
                (file-name-as-directory
                 (file-truename (+sidebar--repository-for number))))))
    (unless ws
      (setq ws (seq-find (lambda (ws) (equal dir (plist-get ws :root))) workspaces)))
    (select-window (+sidebar--main-window))
    (if ws
        (+workspace-switch (plist-get ws :name))
      ;; Skip Doom's find-file prompt; the Claude session replaces it.
      (let ((+workspaces-switch-project-function #'ignore))
        (+workspaces-switch-to-project-h dir)))
    (select-window (+sidebar--main-window))
    dir))

(defun +sidebar/claude ()
  "Start a Claude Code session about the issue at point."
  (interactive)
  (let* ((number (pcase (plist-get (+sidebar--current-node) :id)
                   (`(issue ,n) n)
                   (_ (user-error "Not an issue"))))
         (prompt (+sidebar--claude-prompt
                  number (read-string (format "Issue #%d, complemento: " number)))))
    (require 'claude-code-ide)
    (let ((default-directory (+sidebar--issue-workspace number))
          (claude-code-ide-cli-extra-flags
           (+sidebar--claude-flags claude-code-ide-cli-extra-flags))
          (parse (symbol-function 'claude-code-ide--parse-command-string)))
      (cl-letf (((symbol-function 'claude-code-ide--parse-command-string)
                 (lambda (command)
                   (+sidebar--claude-args (funcall parse command) prompt)))
                ;; Asked only when the project already has a session.
                ((symbol-function 'claude-code-ide--read-instance-name)
                 (lambda (dir &rest _)
                   ;; Bare numbers are reserved for auto-numbering.
                   (let ((used (mapcar #'claude-code-ide-mcp-session-instance-name
                                       (claude-code-ide-mcp--sessions-for-project dir)))
                         (name (format "#%d" number))
                         (i 1))
                     (while (member name used)
                       (setq name (format "#%d-%d" number (cl-incf i))))
                     name))))
        (claude-code-ide)))
    (let ((buffer (window-buffer (+sidebar--main-window))))
      (when (+sidebar--claude-p buffer)
        (+sidebar--move (list 'tab (+workspace-current-name) (+sidebar--key buffer))
                        (list 'issue number)
                        (+sidebar--workspaces))
        (+sidebar--changed)))))

(+sidebar--bind +sidebar-view-mode-map
                "RET" #'+sidebar/open
                "TAB" #'+sidebar/fold
                "<tab>" #'+sidebar/fold
                "m" #'+sidebar/move
                "w" #'+sidebar/worktree
                "c" #'+sidebar/claude
                "o" #'+sidebar/browse
                "a" #'+sidebar/issue-add
                "+" #'+sidebar/group-add
                "r" #'+sidebar/group-rename
                "d" #'+sidebar/delete
                "t" #'+sidebar/todo-add
                "x" #'+sidebar/todo-toggle
                "g" #'+sidebar/refresh
                "H" #'+sidebar/home
                "<mouse-1>" #'+sidebar/mouse
                "<drag-mouse-1>" #'+sidebar/mouse
                ;; Unbound, these select text or repeat the click.
                "<down-mouse-1>" #'ignore
                "<double-down-mouse-1>" #'ignore
                "<double-mouse-1>" #'ignore
                "<triple-down-mouse-1>" #'ignore
                "<triple-mouse-1>" #'ignore)

;;; Issue view

(defvar-local +sidebar--url nil)

(defun +sidebar/browse-this ()
  "Open in the browser what this buffer shows."
  (interactive)
  (browse-url +sidebar--url))

(define-derived-mode +sidebar-issue-mode special-mode "Issue"
  ;; Paragraphs are filled already; this is for code and wide tables.
  (setq truncate-lines t))

(+sidebar--bind +sidebar-issue-mode-map
                "o" #'+sidebar/browse-this
                "q" #'quit-window)

(defun +sidebar--display (name mode url insert)
  "Show buffer NAME in the main window, in MODE, filled by function INSERT."
  (with-current-buffer (get-buffer-create name)
    (let ((inhibit-read-only t))
      (erase-buffer)
      (funcall insert)
      (goto-char (point-min)))
    (funcall mode)
    (setq +sidebar--url url
          buffer-read-only t))
  ;; Outside `with-current-buffer', so that callers go on in this buffer.
  (select-window (+sidebar--main-window))
  (switch-to-buffer name))

(defun +sidebar--open-issue (number)
  "Show issue NUMBER as GitHub renders it."
  (message "Loading issue #%d..." number)
  (pcase-let ((`(,owner ,name) (split-string +sidebar-repo "/")))
    (+sidebar--gh
     (list "api" "graphql" "-f" (concat "query=" +sidebar--issue-query)
           "-f" (concat "owner=" owner) "-f" (concat "name=" name)
           "-F" (format "number=%d" number))
     (lambda (json)
       (+sidebar--display (format "*issue #%d*" number) #'+sidebar-issue-mode
                          (format "https://github.com/%s/issues/%d" +sidebar-repo number)
                          #'ignore)
       ;; Already on display: the text is laid out for the window's width.
       (let ((inhibit-read-only t))
         (+sidebar--insert-html (+sidebar--issue-html json))
         (goto-char (point-min)))))))

;;; PR view

(defvar-local +sidebar--pr nil
  "Plist of the PR in this buffer: :repo :number :base :head.")

(define-derived-mode +sidebar-pr-mode special-mode "PR"
  (setq truncate-lines t))

(+sidebar--bind +sidebar-pr-mode-map
                "RET" #'+sidebar/pr-ediff
                "<mouse-1>" #'+sidebar/pr-ediff-click
                "o" #'+sidebar/browse-this
                "q" #'quit-window)

(defun +sidebar--insert-pr-file (file)
  (let ((beg (point)))
    (insert (propertize (format "%-9s" (plist-get file :status)) 'face 'shadow)
            (propertize (format "%+5d" (plist-get file :additions)) 'face 'success)
            (propertize (format "%6s" (format "-%d" (plist-get file :deletions))) 'face 'error)
            "  "
            (propertize (plist-get file :path) 'mouse-face 'highlight)
            "\n")
    (put-text-property beg (point) '+sidebar-file file)))

(defun +sidebar--open-pr (repo number)
  "List the files changed by PR NUMBER of REPO."
  (message "Loading PR #%d..." number)
  (let ((pr (format "repos/%s/pulls/%d" repo number)))
    (+sidebar--gh
     (list "api" pr "--jq" "[.title, .base.sha, .head.sha, .html_url] | @json")
     (lambda (json)
       (pcase-let ((`(,title ,base ,head ,url) (json-parse-string json :array-type 'list)))
         (+sidebar--gh
          ;; Compare with where the branch started, as GitHub does.
          (list "api" (format "repos/%s/compare/%s...%s" repo base head)
                "--jq" ".merge_base_commit.sha")
          (lambda (merge-base)
            (+sidebar--gh
             (list "api" "--paginate" (concat pr "/files?per_page=100") "--jq"
                   ".[] | [.status, .filename, .previous_filename, .additions, .deletions] | @json")
             (lambda (lines)
               (+sidebar--display
                (format "*PR #%d*" number) #'+sidebar-pr-mode url
                (lambda ()
                  (insert (propertize (format "PR #%d %s" number title) 'face 'bold) "\n\n")
                  (mapc #'+sidebar--insert-pr-file (+sidebar--pr-files lines))))
               (setq +sidebar--pr (list :repo repo :number number
                                        :base (string-trim merge-base) :head head))
               (forward-line 2))))))))))

(defun +sidebar--with-content (repo path ref callback)
  "Call CALLBACK with the text of PATH at REF; with \"\" when PATH is nil."
  (if path
      (+sidebar--gh (list "api" "-H" "Accept: application/vnd.github.raw"
                          (+sidebar--content-endpoint repo path ref))
                    callback)
    (funcall callback "")))

(defun +sidebar--side-buffer (path label text)
  (with-current-buffer (generate-new-buffer
                        (format "%s (%s)" (file-name-nondirectory path) label))
    (insert text)
    ;; Major mode from the name only: no file, so no LSP and no save.
    (let ((buffer-file-name path))
      (delay-mode-hooks (set-auto-mode)))
    (font-lock-mode 1)
    (set-buffer-modified-p nil)
    (setq buffer-read-only t)
    (current-buffer)))

(defun +sidebar/pr-ediff ()
  "Ediff the file at point: PR base against PR. Quitting returns to the list."
  (interactive)
  (let* ((file (or (get-text-property (point) '+sidebar-file) (user-error "No file here")))
         (path (plist-get file :path))
         (sides (+sidebar--pr-sides file))
         (list-buffer (current-buffer))
         (pr +sidebar--pr)
         (repo (plist-get pr :repo)))
    (+sidebar--with-content
     repo (car sides) (plist-get pr :base)
     (lambda (old)
       (+sidebar--with-content
        repo (cdr sides) (plist-get pr :head)
        (lambda (new)
          (select-window (+sidebar--main-window))
          (switch-to-buffer list-buffer)
          (let ((layout (current-window-configuration))
                (a (+sidebar--side-buffer path "base" old))
                (b (+sidebar--side-buffer path (format "PR #%d" (plist-get pr :number)) new)))
            (ediff-buffers
             a b
             (list (lambda ()
                     (add-hook 'ediff-after-quit-hook-internal
                               (lambda ()
                                 (kill-buffer a)
                                 (kill-buffer b)
                                 (set-window-configuration layout))
                               nil t)))))))))))

(defun +sidebar/pr-ediff-click (event)
  (interactive "e")
  (select-window (posn-window (event-start event)))
  (goto-char (posn-point (event-start event)))
  (+sidebar/pr-ediff))
