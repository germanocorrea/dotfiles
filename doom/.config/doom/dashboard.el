;;; $DOOMDIR/dashboard.el -*- lexical-binding: t; -*-
;; Doom's dashboard with what waits for me, from the state of the sidebar.

(require 'cl-lib)
(require 'button)
(require 'text-property-search)

(defvar +dash-width 78 "Widest a column of sections gets.")
(defconst +dash--min-width 60 "Narrowest a column of sections gets.")
(defconst +dash--gap 4 "Space between columns of sections.")

(defvar +dash--column-width nil "Width of the column being drawn.")
(defvar +dash--origin 0 "Where the column being drawn starts.")
(defvar +dash--total nil "Width of all the columns together.")
(defvar +dash--layout-drawn nil "The `+dash--layout' on display.")

(defvar +dash--toggled nil
  "What is not in its first state: (group NAME) folded, (subs NUMBER) unfolded.")
(defvar +dash--drawn nil "The `+dash--data' on display.")

(defconst +dash--states
  '((blocked . "pendente") (error . "erro") (done . "finalizada")
    (working . "trabalhando") (idle . "idle"))
  "Claude Code session states and their labels, most urgent first.")

;;; Data

(defun +dash--sessions (workspaces)
  "Sidebar nodes of the Claude Code sessions, most urgent first."
  (let (nodes)
    (dolist (ws workspaces)
      (dolist (tab (plist-get ws :tabs))
        (let ((key (plist-get tab :key)))
          (when (and (assq (plist-get tab :claude) +dash--states)
                     ;; A buffer can be in several workspaces.
                     (not (cl-some (lambda (n) (equal key (nth 2 (plist-get n :id)))) nodes)))
            (push (list :type 'tab :id (list 'tab (plist-get ws :name) key)
                        :container (+sidebar--tab-container ws key) :tab tab)
                  nodes)))))
    (seq-sort-by (lambda (n)
                   (cl-position (plist-get (plist-get n :tab) :claude) +dash--states :key #'car))
                 #'< (nreverse nodes))))

(defun +dash--todos (nodes)
  "The open todos in the sidebar NODES, inside the groups and issues they are in."
  (cl-loop
   for node in nodes
   append (pcase (plist-get node :type)
            ('todo (unless (plist-get (plist-get node :todo) :done) (list node)))
            ('tasks (+dash--todos (plist-get node :children)))
            ((or 'loose 'group 'issue)
             (when-let* ((children (+dash--todos (plist-get node :children))))
               (list (plist-put (copy-sequence node) :children
                                (seq-sort-by (lambda (n) (if (eq (plist-get n :type) 'todo) 0 1))
                                             #'< children))))))))

(defun +dash--count-todos (nodes)
  (cl-loop for node in nodes
           sum (if (eq (plist-get node :type) 'todo) 1
                 (+dash--count-todos (plist-get node :children)))))

(defun +dash--parents (tree)
  "Unfinished root issues in the sidebar TREE that have sub-issues."
  (let ((nodes (cl-loop
                for section in tree
                append (cl-loop
                        for node in (plist-get section :children)
                        for issue = (plist-get node :issue)
                        for number = (cadr (plist-get node :id))
                        for subs = (and issue
                                        (alist-get number (plist-get +sidebar--state :subs)))
                        when (and subs
                                  (equal (plist-get issue :state) "OPEN")
                                  (not (member (plist-get issue :status)
                                               (cons "Done" +sidebar-hidden-statuses))))
                        collect (list :type 'issue :id (plist-get node :id)
                                      :container (plist-get node :id)
                                      :issue issue :subs subs)))))
    (sort nodes (lambda (a b) (+sidebar--issue-before-p (cadr (plist-get a :id))
                                                        (cadr (plist-get b :id)))))))

(defun +dash--data ()
  "What the sections show; nil while the sidebar is off."
  (when +sidebar-mode
    (let* ((workspaces (+sidebar--workspaces))
           (tree (+sidebar--tree workspaces)))
      (list :layout (+dash--layout)
            :sessions (+dash--sessions workspaces)
            :reviews (+dash--reviews (plist-get +sidebar--state :reviews))
            :todos (+dash--todos tree)
            :parents (+dash--parents tree)))))

(defun +dash--reviews (prs)
  "PRS as ((REPOSITORY PR...)...), with what I approved last."
  (let ((rank (lambda (pr) (if (plist-get pr :approved) 1 0))))
    (seq-sort-by
     (lambda (group) (funcall rank (cadr group)))
     #'<
     (mapcar (lambda (group)
               (cons (car group) (seq-sort-by rank #'< (cdr group))))
             (seq-sort-by #'car #'string<
                          (seq-group-by (lambda (pr) (plist-get pr :repo)) prs))))))

(defun +dash--sub-status (sub)
  (if (equal (plist-get sub :state) "CLOSED") "Done"
    (or (plist-get sub :status) "Sem status")))

(defun +dash--counters (subs)
  "How many of SUBS are in each status, such as \"4/6 done · 2/6 in review\"."
  (let ((statuses (mapcar #'+dash--sub-status subs)))
    (mapconcat (lambda (name)
                 (propertize (format "%d/%d %s" (seq-count (lambda (s) (equal s name)) statuses)
                                     (length subs) (downcase name))
                             'face (or (cadr (alist-get name +sidebar-statuses nil nil #'equal))
                                       'shadow)))
               (seq-filter (lambda (name) (member name statuses))
                           (delete-dups (append '("Done") (mapcar #'car +sidebar-statuses)
                                                ;; Copied: `delete-dups' cuts the list.
                                                statuses nil)))
               (propertize " · " 'face 'shadow))))

;;; Drawing

(defun +dash--layout ()
  "(COLUMNS . WIDTH) of the sections: up to three columns, as the window allows."
  (let* ((window (get-buffer-window +dashboard-name))
         (space (if window (- (window-body-width window) 2) +dash-width))
         (n (max 1 (min 3 (/ (+ space +dash--gap) (+ +dash--min-width +dash--gap))))))
    (cons n (max +dash--min-width
                 (min +dash-width (/ (- space (* (1- n) +dash--gap)) n))))))

(defun +dash--width ()
  (or +dash--column-width (cdr (+dash--layout))))

(defun +dash--to (column)
  "Space up to COLUMN of the sections, which are centered in the window."
  (propertize " " 'display `(space :align-to (- center ,(- (/ (or +dash--total (+dash--width)) 2)
                                                         +dash--origin column)))))

(defun +dash--row (id node &rest parts)
  "Insert PARTS as a line.
ID tells the row from others; NODE is for the sidebar commands."
  (let ((beg (point)))
    (apply #'insert (delq nil parts))
    (insert "\n")
    (add-text-properties beg (point) (list 'line-prefix (+dash--to 0)
                                           '+dash-row id '+sidebar-node node))))

(defun +dash--button (text action &optional help &rest properties)
  (apply #'make-text-button text nil 'action (lambda (_) (funcall action))
         'follow-link t 'help-echo (or help (substring-no-properties text)) properties))

(defun +dash--header (name &optional count)
  (let ((text (if count (format "%s %d " name count) (concat name " "))))
    (insert "\n")
    (+dash--row (list 'header name) nil
                (propertize text 'face 'bold)
                (propertize (make-string (- (+dash--width) (string-width text)) ?─)
                            'face 'shadow))))

(defun +dash--toggle (key)
  (setq +dash--toggled (if (member key +dash--toggled) (remove key +dash--toggled)
                         (cons key +dash--toggled)))
  (+dashboard-reload))

(defun +dash--insert-session (node)
  (pcase-let* ((tab (plist-get node :tab))
               (width (+dash--width))
               (state (plist-get tab :claude))
               (`(,icon ,face) (alist-get state +sidebar--claude-icons)))
    (+dash--row
     (plist-get node :id) node
     (+dash--to 2) (+sidebar--icon icon face) (+dash--to 5)
     (+dash--button (propertize (+sidebar--truncate (plist-get tab :label) (- width 44))
                                'face 'default)
                    (lambda () (+sidebar--open node))
                    (plist-get tab :label))
     (+dash--to (- width 37))
     (propertize (+sidebar--truncate (nth 1 (plist-get node :id)) 16) 'face 'shadow)
     (+dash--to (- width 19))
     (pcase (plist-get node :container)
       (`(issue ,n) (+dash--button (propertize (format "#%d" n) 'face 'font-lock-comment-face)
                                   (lambda () (+sidebar--open-issue n))
                                   (plist-get (+sidebar--issue n) :title))))
     (+dash--to (- width 10))
     (propertize (alist-get state +dash--states) 'face face))))

(defun +dash--insert-reviews (group)
  (let ((repo (car group))
        (width (+dash--width)))
    (+dash--row (list 'repo repo) nil (+dash--to 2) (propertize repo 'face 'shadow))
    (dolist (pr (cdr group))
      (let* ((number (plist-get pr :number))
             (approved (plist-get pr :approved))
             (node (list :type 'pr :id (list 'pr repo number) :pr pr))
             (text (format "#%d %s" number (plist-get pr :title))))
        (+dash--row
         (list 'review repo number) node
         (+dash--to 4) (and approved (+sidebar--icon "nf-md-check_circle" 'shadow))
         (+dash--to 7)
         (+dash--button (propertize (+sidebar--truncate text (- width 27))
                                    'face (if approved 'shadow 'default))
                        (lambda () (+sidebar--open node)) text)
         (+dash--to (- width 18))
         (propertize (+sidebar--truncate (or (plist-get pr :author) "") 18) 'face 'shadow))))))

(defun +dash--insert-todos (nodes depth)
  (dolist (node nodes)
    (let* ((id (plist-get node :id))
           (type (plist-get node :type))
           (column (* 2 (1+ depth)))
           (children (plist-get node :children))
           (folded (and (eq type 'group) (member id +dash--toggled)))
           (title (lambda (text face)
                    (propertize (+sidebar--truncate text (- (+dash--width) column 6))
                                'face face))))
      (when (and (zerop depth) (not (eq node (car nodes))))
        (insert (propertize "\n" 'face '(:height 0.5))))
      (pcase type
        ('todo
         (pcase-let ((`(todo ,pos ,line) id)
                     (text (plist-get (plist-get node :todo) :text)))
           (+dash--row
            ;; Not its position, which changes with the text before it.
            (list 'todo (plist-get node :container) text) node
            (+dash--to column)
            ;; The keyboard has x for this; j and k go from todo to todo.
            (+dash--button (car (+sidebar--label node))
                           (lambda () (+sidebar--toggle-todo pos line) (+sidebar--changed))
                           "Concluir" 'skip t)
            (+dash--to (+ column 3))
            (+dash--button (funcall title text 'default)
                           (lambda () (+sidebar--open node)) text))))
        ('issue
         (let ((text (+dash--issue-title (cadr id) (plist-get node :issue))))
           (+dash--row (cons 'todos id) node (+dash--to column)
                       (+dash--button (funcall title text 'bold)
                                      (lambda () (+sidebar--open node)) text))))
        ('group
         (+dash--row (cons 'todos id) node (+dash--to column)
                     (+dash--button (concat (propertize (if folded "▸ " "▾ ") 'face 'shadow)
                                            (funcall title (upcase (cadr id)) 'bold)
                                            (and folded
                                                 (propertize
                                                  (format " (%d)" (+dash--count-todos children))
                                                  'face 'shadow)))
                                    (lambda () (+dash--toggle id)))))
        ('loose
         (+dash--row (cons 'todos id) node (+dash--to column)
                     (propertize "Não organizados" 'face 'shadow))))
      (unless folded (+dash--insert-todos children (1+ depth))))))

(defun +dash--issue-title (number issue)
  (format "#%d %s" number (or (plist-get issue :title) "")))

(defun +dash--insert-issue (row node column status action)
  "Insert the issue NODE at COLUMN, with STATUS on the right."
  (let* ((issue (plist-get node :issue))
         (text (+dash--issue-title (or (plist-get issue :number) (cadr (plist-get node :id)))
                                   issue))
         (width (+dash--width))
         (face (or (cadr (alist-get status +sidebar-statuses nil nil #'equal)) 'shadow)))
    (+dash--row
     row node (+dash--to column) (car (+sidebar--label node)) (+dash--to (+ column 3))
     (+dash--button (propertize (+sidebar--truncate text (- width column 3 22))
                                'face (if (= column 2) 'bold 'default))
                    action text)
     (+dash--to (- width 20))
     (propertize (+sidebar--truncate status 20) 'face face))))

(defun +dash--insert-parent (node)
  (let* ((number (cadr (plist-get node :id)))
         (subs (plist-get node :subs))
         (key (list 'subs number)))
    (+dash--insert-issue (list 'parent number) node 2
                         (or (plist-get (plist-get node :issue) :status) "Sem status")
                         (lambda () (+sidebar--open node)))
    (+dash--row key node (+dash--to 5)
                (+dash--button (+sidebar--truncate (+dash--counters subs) (- (+dash--width) 5))
                               (lambda () (+dash--toggle key)) "Mostrar ou esconder as subissues"))
    (when (member key +dash--toggled)
      (dolist (sub subs)
        (let* ((n (plist-get sub :number))
               ;; Elsewhere, the number means another issue in our repository.
               (ours (equal (plist-get sub :repo) +sidebar-repo))
               (id (and ours (list 'issue n))))
          (+dash--insert-issue (list 'sub number n (plist-get sub :repo))
                               (list :type 'issue :id id :container id
                                     :issue (plist-put (copy-sequence sub)
                                                       :status (+dash--sub-status sub)))
                               5 (+dash--sub-status sub)
                               (lambda ()
                                 (if ours (+sidebar--open-issue n)
                                   (browse-url (plist-get sub :url))))))))))

(defun +dash--shortcuts ()
  '(("Focar sidebar"          "SPC TAB o" +sidebar/focus)
    ("Novo worktree + Claude" "SPC TAB w" +worktree/new)
    ("Remover worktree"       "SPC TAB W" +worktree/remove)
    ("Novo todo"              "t"         +dash/todo-add)
    ("Atualizar do GitHub"    "g"         +dash/refresh)))

(defun +dash-widget-margin ()
  ;; Doom removes empty lines from the top.
  (insert " \n"))

(defun +dash--insert-shortcuts ()
  (+dash--header "ATALHOS")
  (pcase-dolist (`(,label ,key ,command) (+dash--shortcuts))
    (+dash--row (list 'shortcut label) nil (+dash--to 2)
                (+dash--button (propertize label 'face 'default)
                               (lambda () (call-interactively command)))
                (+dash--to 45) (propertize key 'face 'font-lock-constant-face))))

(defun +dash--columns (data n)
  "The functions that draw DATA, split in N columns; one column without DATA."
  (let ((footer (list #'+dash--insert-shortcuts)))
    (if (not data)
        (list footer)
      (let* ((sessions (plist-get data :sessions))
             (todos (plist-get data :todos))
             (parents (plist-get data :parents))
             (reviews (plist-get data :reviews))
             (waiting
              (list (lambda ()
                      (+dash--header "SESSÕES" (length sessions))
                      (mapc #'+dash--insert-session sessions))
                    (lambda ()
                      (+dash--header "REVIEWS" (cl-loop for (_ . prs) in reviews
                                                        sum (cl-count-if-not
                                                             (lambda (pr) (plist-get pr :approved))
                                                             prs)))
                      (mapc #'+dash--insert-reviews reviews))))
             (todo (list (lambda ()
                           (+dash--header "TODOS" (+dash--count-todos todos))
                           (+dash--insert-todos todos 0))))
             (rest (cons (lambda ()
                           (+dash--header "ISSUES PAI" (length parents))
                           (mapc #'+dash--insert-parent parents))
                         footer)))
        (pcase n
          (1 (list (append waiting todo rest)))
          (2 (list (append waiting todo) rest))
          (_ (list waiting todo rest)))))))

(defun +dash--column-lines (sections index)
  "Draw SECTIONS as the column INDEX and return its lines."
  (let* ((+dash--origin (* index (+ +dash--column-width +dash--gap)))
         (text (with-temp-buffer
                 (mapc #'funcall sections)
                 (buffer-string))))
    (butlast (split-string text "\n"))))

(defun +dash--insert-columns (columns)
  "Insert the sections of COLUMNS side by side."
  (let* ((+dash--total (- (* (length columns) (+ +dash--column-width +dash--gap))
                          +dash--gap))
         (lines (seq-map-indexed #'+dash--column-lines columns)))
    (while (cl-some #'identity lines)
      (cl-loop for cell on lines
               for index from 0
               for line = (pop (car cell))
               ;; Blank lines have no prefix and take no space.
               for prefix = (and line (> (length line) 0)
                                 (get-text-property 0 'line-prefix line))
               when prefix
               do (remove-text-properties 0 (length line) '(line-prefix nil) line)
               (put-text-property 0 (length line) '+dash-column index line)
               (insert (propertize " " 'display (get-text-property 0 'display prefix))
                       line))
      (insert "\n"))))

(defun +dash-widget ()
  "Draw the sections."
  (let* ((data (+dash--data))
         (layout (+dash--layout))
         (+dash--column-width (cdr layout))
         (columns (+dash--columns data (car layout))))
    (setq +dash--drawn data
          +dash--layout-drawn layout)
    (if (cdr columns)
        (+dash--insert-columns columns)
      (mapc #'funcall (car columns)))
    (insert "\n")))

;;; Moving

(defun +dash--buttons ()
  "Buttons that the keyboard goes through, one column after the other."
  (let ((button (or (button-at (point-min)) (next-button (point-min))))
        buttons)
    (while button
      (unless (button-get button 'skip) (push button buttons))
      (setq button (next-button (button-end button))))
    (sort (nreverse buttons) (lambda (a b) (< (+dash--order (button-start a))
                                              (+dash--order (button-start b)))))))

(defun +dash--column (pos)
  (or (get-text-property pos '+dash-column) 0))

(defun +dash--order (pos)
  (+ (* (+dash--column pos) (1+ (buffer-size))) pos))

(defun +dash--go (button)
  (when button
    (goto-char (button-start button))
    (when-let* ((help (button-get button 'help-echo)))
      (message "%s" help))))

(defun +dash/next-button (n)
  "Go N buttons down the column, then to the next column."
  (interactive "p")
  (dotimes (_ (abs n))
    (let ((here (+dash--order (point))))
      (+dash--go (if (> n 0)
                     (seq-find (lambda (b) (> (+dash--order (button-start b)) here))
                               (+dash--buttons))
                   (seq-find (lambda (b) (< (+dash--order (button-start b)) here))
                             (reverse (+dash--buttons))))))))

(defun +dash/previous-button (n)
  "Go N buttons up the column, then to the previous column."
  (interactive "p")
  (+dash/next-button (- n)))

(defun +dash/next-column (n)
  "Go to the button N columns to the right that is nearest to this line."
  (interactive "p")
  (let* ((column (+ (+dash--column (point)) n))
         (line (line-number-at-pos))
         (distance (lambda (b) (abs (- (line-number-at-pos (button-start b)) line)))))
    (+dash--go (car (seq-sort-by distance #'<
                                 (seq-filter (lambda (b)
                                               (= (+dash--column (button-start b)) column))
                                             (+dash--buttons)))))))

(defun +dash/previous-column (n)
  "Like `+dash/next-column', to the left."
  (interactive "p")
  (+dash/next-column (- n)))

;;; Redrawing

(defun +dash--keep-place (redraw &rest args)
  "Call REDRAW; keep point on its row, and that row where it is on the screen."
  (let ((buffer (get-buffer +dashboard-name)))
    (if (not buffer)
        (apply redraw args)
      (let* ((window (get-buffer-window buffer))
             (point (if window (window-point window) (with-current-buffer buffer (point))))
             (row (get-text-property point '+dash-row buffer))
             column above)
        (with-current-buffer buffer
          (save-excursion
            (goto-char point)
            (setq column (- point (max (line-beginning-position)
                                       (or (previous-single-property-change
                                            (min (1+ point) (point-max)) '+dash-row)
                                           (point-min))))
                  above (and window (count-lines (window-start window)
                                                 (line-beginning-position))))))
        (prog1 (apply redraw args)
          (with-current-buffer buffer
            (when-let* ((row)
                        (found (save-excursion
                                 (goto-char (point-min))
                                 (text-property-search-forward '+dash-row row #'equal))))
              (goto-char (prop-match-beginning found))
              (let ((start (save-excursion (forward-line (- (or above 0))) (point))))
                (goto-char (min (+ (point) column)
                               (1- (prop-match-end found))
                               (line-end-position)))
                (when window
                  (set-window-start window start t)
                  (set-window-point window (point))
                  (+dash--record-place window))))))))))

(defun +dash--record-place (&optional window)
  "Tell Doom the place it goes back to whenever a window changes size.
By itself it records that only when a button is pushed."
  (when (eq (window-buffer window) (get-buffer +dashboard-name))
    (set-window-parameter window '+dashboard-last-window-start (window-start window))
    (set-window-parameter window '+dashboard-last-position (window-point window))))

(defun +dash--refresh ()
  "Draw the dashboard again if it is on display and out of date."
  (when (and (get-buffer-window +dashboard-name)
             (not (equal (+dash--data) +dash--drawn)))
    (+dashboard-reload)))

(defun +dash--resize-h (&rest _)
  "Draw the dashboard again when the window calls for another layout."
  (unless (equal (+dash--layout) +dash--layout-drawn)
    (+dashboard-reload)))

;;; Commands

(defun +dash--with-sidebar (command)
  "Call COMMAND, which saves the state of the sidebar, after loading that state."
  (unless +sidebar-mode (+sidebar-mode +1))
  (call-interactively command))

(defun +dash/refresh ()
  "Fetch the issues from GitHub again."
  (interactive)
  (+dash--with-sidebar #'+sidebar/refresh))

(defun +dash/todo-add (text)
  "Add the todo TEXT to the group or issue at point, or to no one."
  (interactive
   (list (read-string (format "New todo in %s: "
                              (pcase (+dash--container)
                                (`(issue ,n) (format "#%d" n))
                                (`(group ,name) name)
                                (_ "Não organizados"))))))
  (unless +sidebar-mode (+sidebar-mode +1))
  (+sidebar--add-todo (+dash--container) text)
  (+sidebar--changed))

(defun +dash--container ()
  (or (plist-get (+sidebar--node-at (point)) :container) '(loose)))

(+sidebar--bind +dashboard-mode-map
                "g" #'+dash/refresh
                "t" #'+dash/todo-add
                "x" #'+sidebar/todo-toggle
                "o" #'+sidebar/browse
                "w" #'+sidebar/worktree
                "h" #'+dash/previous-column
                "l" #'+dash/next-column)

;; Over Doom's remaps, which follow the order of the buffer, across the columns.
(dolist (command '(forward-button evil-next-line evil-next-visual-line evil-paste-pop-next))
  (define-key +dashboard-mode-map (vector 'remap command) #'+dash/next-button))
(dolist (command '(backward-button evil-previous-line evil-previous-visual-line evil-paste-pop))
  (define-key +dashboard-mode-map (vector 'remap command) #'+dash/previous-button))

;; At the top: centered, everything would move when a row comes or goes.
(setq +dashboard-anchor '(top . center)
      +dashboard-banner-vertical-padding '(0 . 1)
      +dashboard-functions '(+dash-widget-margin
                             +dashboard-widget-banner
                             +dash-widget
                             +dashboard-widget-loaded))

(advice-add '+dashboard-reload :around #'+dash--keep-place)
(add-hook '+sidebar-render-hook #'+dash--refresh)
(add-hook '+dashboard-mode-hook
          (defun +dash--setup-h ()
            ;; After Doom's own function, which moves point to a button.
            (add-hook 'post-command-hook #'+dash--record-place 90 t)
            (add-hook 'window-size-change-functions #'+dash--resize-h nil t)))
