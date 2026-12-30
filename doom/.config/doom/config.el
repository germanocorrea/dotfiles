;;; $DOOMDIR/config.el -*- lexical-binding: t; -*-

;; Doom exposes five (optional) variables for controlling fonts in Doom:
;;
;; - `doom-font' -- the primary font to use
;; - `doom-variable-pitch-font' -- a non-monospace font (where applicable)
;; - `doom-big-font' -- used for `doom-big-font-mode'; use this for
;;   presentations or streaming.
;; - `doom-symbol-font' -- for symbols
;; - `doom-serif-font' -- for the `fixed-pitch-serif' face
;;
;; See 'C-h v doom-font' for documentation and more examples of what they
;; accept. For example:
;;
;;(setq doom-font (font-spec :family "Fira Code" :size 12 :weight 'semi-light)
;;      doom-variable-pitch-font (font-spec :family "Fira Sans" :size 13))
;;
;; If you or Emacs can't find your font, use 'M-x describe-font' to look them
;; up, `M-x eval-region' to execute elisp code, and 'M-x doom/reload-font' to
;; refresh your font settings. If Emacs still can't find your font, it likely
;; wasn't installed correctly. Font issues are rarely Doom issues!

;; There are two ways to load a theme. Both assume the theme is installed and
;; available. You can either set `doom-theme' or manually load a theme with the
;; `load-theme' function.

;; Whenever you reconfigure a package, make sure to wrap your config in an
;; `with-eval-after-load' block, otherwise Doom's defaults may override your
;; settings. E.g.
;;
;;   (with-eval-after-load 'PACKAGE
;;     (setq x y))
;;
;; The exceptions to this rule:
;;
;;   - Setting file/directory variables (like `org-directory')
;;   - Setting variables which explicitly tell you to set them before their
;;     package is loaded (see 'C-h v VARIABLE' to look them up).
;;   - Setting doom variables (which start with 'doom-' or '+').
;;
;; Here are some additional functions/macros that will help you configure Doom.
;;
;; - `load!' for loading external *.el files relative to this one
;; - `add-load-path!' for adding directories to the `load-path', relative to
;;   this file. Emacs searches the `load-path' when you load packages with
;;   `require' or `use-package'.
;; - `map!' for binding new keys
;;
;; To get information about any of these functions/macros, move the cursor over
;; the highlighted symbol at press 'K' (non-evil users must press 'C-c c k').
;; This will open documentation for it, including demos of how they are used.
;; Alternatively, use `C-h o' to look up a symbol (functions, variables, faces,
;; etc).
;;
;; You can also try 'gd' (or 'C-c c d') to jump to their definition and see how
;; they are implemented.

;; (setq doom-theme 'doom-one)
;; (setq doom-theme 'doom-laserwave)
;; (setq doom-theme 'doom-horizon)
;;(setq doom-theme 'doom-manegarm)
;;(setq doom-theme 'doom-opera)
;; (setq doom-theme 'doom-sourcerer)
;; (setq doom-theme 'doom-rose-pine)

(setq user-full-name "Germano Bruscato Corrêa"
      user-mail-address "germanobruscato@gmail.com")

;; ANDROID-AWARE CONF
(defun not-android ()
  (not (eq system-type 'android)))

;; LAYOUT & STYLE
(setq display-line-numbers-type t)
;; (if my/ubuntu-p
;;     (add-to-list 'default-frame-alist '(undecorated . t))
;;   (add-to-list 'default-frame-alist '(alpha-background . 85)))
(add-to-list 'default-frame-alist '(undecorated . t))
(add-to-list 'default-frame-alist '(alpha-background . 85))
(setq doom-theme 'doom-jetbrains-islands-dark)
(setq doom-font (font-spec :family "JetBrainsMono Nerd Font" :size 14))
(use-package mixed-pitch
  :hook
  ;; If you want it in all text modes:
  (text-mode . mixed-pitch-mode))
(when (modulep! :lang org)
  (setq doom-variable-pitch-font (font-spec :family "Faculty Glyphic" :size 16))
  (add-hook 'org-mode-hook #'variable-pitch-mode)
  (add-hook 'org-mode-hook (lambda () (display-line-numbers-mode -1)))
  (custom-set-faces! ;; Line spacing in org titles
    '(org-level-1 :height 1.35 :line-spacing 0.2)
    '(org-level-2 :height 1.2  :line-spacing 0.15)
    '(org-level-3 :height 1.1  :line-spacing 0.1)))

(windmove-default-keybindings)

;; TABS - workspace & buffer bar
(after! tab-bar
  (setq tab-bar-show t
        tab-bar-new-tab-to-last t
        tab-bar-tab-hints nil
        tab-bar-close-button-show nil
        tab-bar-new-tab nil))


;; ORGMODE
(when (modulep! :lang org)
  (setq org-directory "~/org/")
  (setq org-roam-directory "~/org/roam")
  (org-roam-db-autosync-mode)
  (add-to-list 'display-buffer-alist
               '("\\*org-roam\\*"
                 (display-buffer-in-direction)
                 (direction . right)
                 (window-width . 0.33)
                 (window-height . fit-window-to-buffer)))
  (require 'org-roam-protocol)
  (use-package! websocket
    :after org-roam)

  (use-package! org-roam-ui
    :after org-roam ;; or :after org
    ;;         normally we'd recommend hooking orui after org-roam, but since org-roam does not have
    ;;         a hookable mode anymore, you're advised to pick something yourself
    ;;         if you don't care about startup time, use
    ;;  :hook (after-init . org-roam-ui-mode)
    :config
    (setq org-roam-ui-sync-theme t
          org-roam-ui-follow t
          org-roam-ui-update-on-save t
          org-roam-ui-open-on-start t))

  (setq org-log-done 'note)
  (setq org-icalendar-include-todo 'y)
  (setq org-agenda-files (directory-files-recursively org-directory "org$"))
  (setq org-icalendar-combined-agenda-file (concat org-directory "public/orgmode.ics"))
  (setq org-icalendar-use-deadline '(event-if-todo-not-done))
  (setq org-icalendar-use-scheduled '(event-if-todo-not-done))
  ;;(setq org-icalendar-after-save-hook )
  (setq org-agenda-span 30)
  (defun org-summary-todo (n-done n-not-done)
    "Switch entry to DONE when all subentries are done, to TODO otherwise."
    (let (org-log-done org-log-states)   ; turn off logging
      (org-todo (if (= n-not-done 0) "DONE" "TODO"))))
  ;; (setq org-agenda-include-diary t)

  ;;(setq org-latex-image-default-scale 0.5)
  (setq org-format-latex-options '(:foreground default :background "Transparent" :scale 1))
  (setq org-export-with-broken-links 'y)
  (setq org-pad-client 'web)
  (after! org-roam
    (add-hook 'org-mode-hook
              (lambda ()
                (when (org-roam-file-p)
                  (unless (get-buffer-window org-roam-buffer)
                    (org-roam-buffer-toggle))))))
  (add-hook 'auto-save-hook 'org-save-all-org-buffers)

  (use-package! phscroll
    :defer t
    :config
    (setq org-startup-truncated nil)
    (with-eval-after-load "org"
      (require 'org-phscroll))))

;; SPELLCHECK
;; (setq ispell-program-name "hunspell")
;; (setq ispell-dictionary "pt_BR,en_US")
;; (with-eval-after-load "ispell"
;;   (setq ispell-hunspell-dict-map-alist nil)
;;   (setq ispell-local-dictionary "pt_BR,en_US")
;;   (add-to-list 'ispell-local-dictionary-alist
;;                '("pt_BR,en_US" "[[:alpha:]]" "[^[:alpha:]]" "[']" nil ("-d" "pt_BR,en_US") nil utf-8)))

;; NVM
;; (let ((nvm-bin (car (last (sort (file-expand-wildcards "~/.nvm/versions/node/*/bin") #'string<)))))
;;   (when nvm-bin
;;     (add-to-list 'exec-path nvm-bin)))
(let ((path-from-nvm
       (string-trim
        (shell-command-to-string
         "zsh -c 'export NVM_DIR=$HOME/.nvm; source $NVM_DIR/nvm.sh; nvm use default >/dev/null 2>&1; echo $PATH'"))))
  (when (and path-from-nvm (not (string-empty-p path-from-nvm)))
    (setenv "PATH" path-from-nvm)
    (setq exec-path (append (split-string path-from-nvm ":") exec-path))))

;; LSP - PHPantom (PHP language server)
(after! lsp-mode
  (lsp-register-client
   (make-lsp-client
    :new-connection (lsp-stdio-connection '("phpantom_lsp"))
    :activation-fn (lsp-activate-on "php")
    :server-id 'phpantom-ls)))

(autoload 'jflex-mode "jflex-mode" nil t)
(setq auto-mode-alist (cons '("\\(\\.flex\\|\\.jflex\\)\\'" . jflex-mode) auto-mode-alist))

(with-eval-after-load 'lsp-mode
  (dolist (re '("[/\\\\]\\.git\\'"
                "[/\\\\]node_modules\\'"
                "[/\\\\]vendor\\'"
                "[/\\\\]libs[/\\\\]vendor\\'"
                "[/\\\\]\\.claude[/\\\\]worktrees\\'"
                "[/\\\\]build\\'"
                "[/\\\\]tmp\\'"
                "[/\\\\]tmp_ai_docs\\'"
                "[/\\\\]downloads\\'"
                "[/\\\\]\\.codegen[/\\\\]generated\\'"
                "[/\\\\]coverage\\'"
                "[/\\\\]tests-coverage\\'"
                "[/\\\\]\\.jest-cache\\'"
                "[/\\\\]images\\'"
                "[/\\\\]spikes\\'"
                "[/\\\\]\\.opencode\\'"
                "[/\\\\]\\.\\(idea\\|vscode\\|cursor\\|windsurf\\|devin\\|gemini\\)\\'"))
    (add-to-list 'lsp-file-watch-ignored-directories re)))

(setq lsp-file-watch-threshold 15000)

;; MAGIT CONFIG
(after! magit
  (setq magit-diff-refine-hunk 'all)
  (setq magit-diff-refine-ignore-whitespace t)
  (setq magit-diff-fontify-hunk 'all))

;; EDIFF
(after! ediff
  (setq ediff-split-window-function 'split-window-horizontally)
  (setq ediff-window-setup-function 'ediff-setup-windows-plain)
  (setq ediff-auto-refine 'on)
  )
(custom-set-faces!
  ;; No :inherit: the magit/diff faces set a foreground that hides the syntax colors.
  `(ediff-current-diff-A :inherit unspecified :foreground unspecified :background ,(doom-blend 'red 'bg 0.2) :extend t)
  `(ediff-current-diff-B :inherit unspecified :foreground unspecified :background ,(doom-blend 'green 'bg 0.2) :extend t)
  `(ediff-fine-diff-A :inherit unspecified :foreground unspecified :background ,(doom-blend 'red 'bg 0.4))
  `(ediff-fine-diff-B :inherit unspecified :foreground unspecified :background ,(doom-blend 'green 'bg 0.4)))
(add-hook 'ediff-startup-hook #'scroll-all-mode)
(add-hook 'ediff-quit-hook (lambda () (scroll-all-mode -1)))

;; INDENT BARS
(setq
 indent-bars-color '(highlight :face-bg t :blend 0.15)
 indent-bars-pattern "."
 indent-bars-width-frac 0.1
 indent-bars-pad-frac 0.1
 indent-bars-zigzag nil
 indent-bars-color-by-depth '(:regexp "outline-\\([0-9]+\\)" :blend 1) ; blend=1: blend with BG only
 indent-bars-highlight-current-depth '(:blend 0.5) ; pump up the BG blend on current
 indent-bars-display-on-blank-lines t)

;; TAB-BARS
(setq centaur-tabs-style "chamfer")
(setq centaur-tabs-height 32)
(setq centaur-tabs-set-bar t)

;; AGENT-SHELL
(require 'acp)
(require 'agent-shell)
(use-package! agent-shell
  :ensure t
  :ensure-system-package
  ((claude . "curl -fsSL https://claude.ai/install.sh | bash")
   (claude-agent-acp . "npm install -g @agentclientprotocol/claude-agent-acp")))

(setq agent-shell-anthropic-claude-environment
      (agent-shell-make-environment-variables :inherit-env t))

(setq agent-shell-anthropic-authentication
      (agent-shell-anthropic-make-authentication :login t))

(setq agent-shell-antigravity-authentication
      (agent-shell-antigravity-make-authentication :login t))

(setq agent-shell-preferred-agent-config (agent-shell-anthropic-make-claude-code-config))

;; CLAUDE
(use-package! claude-code-ide
  :bind ("C-c C-'" . claude-code-ide-menu) ; Set your favorite keybinding
  :config
  (claude-code-ide-emacs-tools-setup)) ; Optionally enable Emacs MCP tools
(setq claude-code-ide-terminal-backend 'ghostel)

;; `solaire-mode' lightens non-file buffers; keep Claude as dark as code buffers.
(defun +claude-code-ide-real-buffer-p ()
  (string-prefix-p "*claude-code[" (buffer-name)))
(after! solaire-mode
  (add-function :before-until solaire-mode-real-buffer-fn
                #'+claude-code-ide-real-buffer-p))

;; Doom gives ghostel buffers the lighter solaire background.
(add-hook 'solaire-global-mode-hook
          (defun +ghostel-dark-background-h ()
            (with-eval-after-load 'ghostel-faces
              (dolist (fr (cons t (frame-list)))
                (set-face-attribute 'ghostel-default fr :inherit 'default))))
          ;; After Doom's `+ghostel-init-solaire-h'.
          100)

;; Show sessions in the current window, as a centaur tab of their project.
(setq claude-code-ide-use-side-window nil)
(defun +claude-code-ide-same-window-a (fn buffer)
  ;; Overrides the Doom popup rules in `display-buffer-alist'.
  (let ((display-buffer-overriding-action '(display-buffer-same-window)))
    (funcall fn buffer)))
(advice-add 'claude-code-ide--display-buffer-in-side-window
            :around #'+claude-code-ide-same-window-a)
(setq centaur-tabs-custom-buffer-groups
      (lambda ()
        ;; Same group name as file buffers get from `centaur-tabs-project-name'.
        (when-let* (((bound-and-true-p claude-code-ide--session))
                    (project (project-current)))
          (format "Project: %s" (expand-file-name (project-root project))))))

;; Doom caches each project's file list (persistently). Files that agents,
;; the shell or git create never enter it, so `SPC SPC' misses them. fd
;; lists a project fast enough to skip the cache.
;; Doom sets 'hybrid, which re-filters fd's output in elisp: 3 s on 75k
;; files (tinyerp). 'alien passes the ignore rules to fd: 0.3 s, same list.
(after! projectile
  (setq projectile-enable-caching nil
        projectile-indexing-method 'alien))

;; WORKTREES
;; Doom falls back to .project as projectile's dirconfig; tinyerp's .project is
;; Eclipse XML, so every line became an ignore rule and projectile warned.
(after! projectile
  (advice-remove 'projectile-dirconfig-file
                 #'projectile-dirconfig-file@support-dotproject-file))

(defun +worktree--main-checkout (dir)
  "Checkout holding DIR: the part before /.claude/worktrees/, else DIR."
  (if (string-match "\\`\\(.*?\\)/\\.claude/worktrees/" dir)
      (match-string 1 dir)
    dir))

(defun +worktree--tinyerp-script (checkout name)
  "tinyerp's worktree script NAME when CHECKOUT is tinyerp's main checkout."
  (let ((script (expand-file-name (concat ".agents/skills/worktree/scripts/" name)
                                  checkout)))
    (and (equal (file-name-nondirectory (directory-file-name checkout)) "tinyerp")
         (file-executable-p script)
         script)))

(defun +worktree--run (script &rest args)
  "Run SCRIPT with ARGS and return its last output line."
  (with-current-buffer (get-buffer-create "*worktree script*")
    (erase-buffer)
    (if (zerop (apply #'call-process script nil t nil args))
        (car (last (split-string (buffer-string) "\n" t)))
      (pop-to-buffer (current-buffer))
      (user-error "%s failed" (file-name-nondirectory script)))))

(defun +worktree/new (branch)
  "Create BRANCH in <main worktree>/.claude/worktrees/, open it as a
workspace and start a Claude Code session there."
  (interactive (progn (require 'magit)
                      (list (magit-read-string-ns "New worktree branch"))))
  (unless (magit-toplevel)
    (user-error "Not in a git repository"))
  ;; The first worktree is the main one; nest there even when called
  ;; from inside another worktree.
  (let* ((script (+worktree--tinyerp-script
                  (+worktree--main-checkout (magit-toplevel)) "criar.sh"))
         (dir (file-name-as-directory
               (if script
                   ;; tinyerp's script picks the path and replicates local configs.
                   (+worktree--run script branch)
                 (expand-file-name (concat ".claude/worktrees/"
                                           (string-replace "/" "-" branch))
                                   (caar (magit-list-worktrees)))))))
    (unless (or script
                (zerop (magit-call-git "worktree" "add" "-b" branch dir)))
      (magit-process-buffer)
      (user-error "git worktree add failed"))
    (projectile-add-known-project dir)
    ;; Skip Doom's find-file prompt; the Claude session replaces it.
    (let ((+workspaces-switch-project-function #'ignore))
      (+workspaces-switch-to-project-h dir))
    (let ((default-directory dir))
      (claude-code-ide))))

(defun +worktree/remove ()
  "Kill the current worktree workspace and its Claude session, remove the
worktree, then offer to delete its branch."
  (interactive)
  (require 'magit)
  (let* ((ws (+workspace-current-name))
         (dir (persp-parameter '+workspace-project (+workspace-get ws))))
    ;; A linked worktree has a .git file; the main one has a .git directory.
    (unless (and dir (file-regular-p (expand-file-name ".git" dir)))
      (user-error "Workspace '%s' is not a linked worktree" ws))
    (let* ((default-directory dir)
           (branch (magit-get-current-branch))
           (main (caar (magit-list-worktrees)))
           (dirty (or (magit-anything-modified-p) (magit-untracked-files)))
           (script (+worktree--tinyerp-script (+worktree--main-checkout dir)
                                              "remover.sh")))
      ;; tinyerp's script removes only clean worktrees.
      (when (and script dirty)
        (user-error "%s has uncommitted changes; commit or discard them first" ws))
      (unless (if dirty
                  (yes-or-no-p (format "%s has uncommitted changes. Remove anyway? " ws))
                (y-or-n-p (format "Remove worktree %s? " ws)))
        (user-error "Aborted"))
      ;; Kill first: the Claude session must not outlive its directory.
      (+workspace/kill ws)
      (let ((default-directory main))
        (if script
            ;; Also frees the worktree's tinystack port.
            (+worktree--run script (directory-file-name dir))
          (unless (zerop (apply #'magit-call-git "worktree" "remove"
                                (append (and dirty '("--force")) (list dir))))
            (magit-process-buffer)
            (user-error "git worktree remove failed")))
        (projectile-remove-known-project dir)
        (when (and branch (y-or-n-p (format "Delete branch %s? " branch)))
          (unless (or (zerop (magit-call-git "branch" "-d" branch))
                      (and (y-or-n-p (format "%s is not merged. Force delete? " branch))
                           (zerop (magit-call-git "branch" "-D" branch))))
            (message "Kept branch %s" branch)))))))

(map! :leader :desc "New worktree + Claude" "TAB w" #'+worktree/new)
(map! :leader :desc "Remove worktree" "TAB W" #'+worktree/remove)

;; Custom tools for emacs claude mcp:
;; (claude-code-ide-make-tool
;;  :function #'function-name     ; The Emacs function to call
;;  :name "tool_name"             ; Name for Claude to use (snake_case recommended)
;;  :description "..."            ; Human-readable description
;;  :args '((:name "param1"       ; List of argument specifications
;;           :type string         ; Type: string, number, integer, boolean, etc.
;;           :description "..."   ; What this parameter does
;;           :optional t)))       ; Optional parameters marked with :optional t

;; WORKSPACES SIDEBAR
;;; Workspace sidebar: lists every workspace and its buffers
(defvar +persp-sidebar-buffer-name "*Workspaces*")
(defvar +persp-sidebar-width 32)
(defvar +persp-sidebar--timer nil)

(defun +persp-sidebar--goto-buffer (ws buf)
  (unless (equal ws (+workspace-current-name))
    (+workspace-switch ws))
  (when (window-parameter nil 'window-side)
    (select-window (get-mru-window nil nil t)))
  (switch-to-buffer buf))

(defvar +persp-sidebar--claude-icons
  '((working "nf-md-progress_clock" font-lock-function-name-face)
    (blocked "nf-md-alert_circle"   font-lock-keyword-face)
    (error   "nf-md-close_circle"   error)
    (done    "nf-md-check_circle"   success)
    (idle    "nf-md-sleep"          shadow))
  "Claude Code session state -> (ICON FACE).")

(defun +persp-sidebar--claude-p (b)
  (and (fboundp 'claude-code-ide--session-buffer-p)
       (claude-code-ide--session-buffer-p b)))

(defun +persp-sidebar--claude-label (b)
  "Return \"ICON NAME\" for Claude Code buffer B, or nil for other buffers."
  (when (+persp-sidebar--claude-p b)
    (let* ((title (and (boundp 'ghostel-title) (buffer-local-value 'ghostel-title b)))
           ;; Claude Code reports its state through OSC 7501, which
           ;; ghostel keeps as program status records.
           (state (or (and (fboundp 'ghostel-status-buffer-state)
                           (ghostel-status-buffer-state
                            b '(blocked error done working idle)))
                      'idle))
           (icon (alist-get state +persp-sidebar--claude-icons))
           (glyph (nerd-icons-mdicon (car icon) :face (cadr icon))))
      ;; nerd-icons sets `font-lock-face', which any `face' on the row hides.
      (concat (propertize glyph 'face (get-text-property 0 'font-lock-face glyph))
              " "
              (if (and title (not (string-empty-p title)))
                  title
                (claude-code-ide--session-display-name
                 (claude-code-ide--buffer-session b)))))))

(defun +persp-sidebar--root (ws)
  "Project directory of workspace WS, or nil."
  (when-let* ((persp (+workspace-get ws t))
              (dir (or (persp-parameter '+workspace-project persp)
                       ;; Workspaces recycled from "main" lack the parameter.
                       (cl-some (lambda (b)
                                  (and (doom-real-buffer-p b)
                                       (doom-project-root
                                        (buffer-local-value 'default-directory b))))
                                (+workspace-buffer-list persp)))))
    (file-name-as-directory (file-truename dir))))

(defun +persp-sidebar--git-branch (root)
  "Branch checked out in ROOT, short SHA when detached, or nil."
  (when-let* ((dotgit (expand-file-name ".git" root))
              (gitdir (cond ((file-directory-p dotgit) dotgit)
                            ;; Worktrees have a .git file pointing at the gitdir.
                            ((file-regular-p dotgit)
                             (with-temp-buffer
                               (insert-file-contents dotgit)
                               (when (re-search-forward "^gitdir: \\(.+\\)$" nil t)
                                 (expand-file-name (match-string 1) root))))))
              (head (expand-file-name "HEAD" gitdir))
              ((file-readable-p head)))
    (with-temp-buffer
      (insert-file-contents head)
      (if (re-search-forward "^ref: refs/heads/\\(.+\\)$" nil t)
          (match-string 1)
        (buffer-substring 1 (min 8 (point-max)))))))

(defun +persp-sidebar--insert-workspace (ws root depth current)
  (let ((active (equal ws current))
        (indent (make-string (* 2 depth) ?\s)))
    (insert indent)
    (insert-text-button
     (concat (if active "● " "○ ") ws)
     'face (if active 'font-lock-keyword-face 'bold)
     'follow-link t
     'action (lambda (_) (+workspace-switch ws) (+persp-sidebar--show)))
    (insert "\n")
    (when-let ((branch (and root (+persp-sidebar--git-branch root))))
      (insert indent "  "
              (nerd-icons-mdicon "nf-md-source_branch" :face 'font-lock-comment-face)
              " " (propertize branch 'face 'font-lock-comment-face) "\n"))
    (let ((bufs (seq-filter #'doom-real-buffer-p
                            (+workspace-buffer-list (+workspace-get ws)))))
      ;; Claude sessions first, then the other buffers.
      (dolist (b (append (seq-filter #'+persp-sidebar--claude-p bufs)
                         (seq-remove #'+persp-sidebar--claude-p bufs)))
        (insert indent "   ")
        (let ((beg (point)))
          (insert (or (+persp-sidebar--claude-label b) (buffer-name b)))
          ;; Appended, so the state icon keeps its own color.
          (add-face-text-property
           beg (point)
           (if (and active (eq b (window-buffer (get-mru-window nil nil t))))
               'highlight 'default)
           t)
          (make-text-button beg (point)
                            'follow-link t
                            'action (lambda (_) (+persp-sidebar--goto-buffer ws b))))
        (insert "\n")))))

(defun +persp-sidebar--render (&rest _)
  (when-let ((sb (get-buffer +persp-sidebar-buffer-name)))
    (with-current-buffer sb
      (let* ((inhibit-read-only t)
             (current (+workspace-current-name))
             (pt (point))
             (names (+workspace-list-names))
             (roots (mapcar (lambda (ws) (cons ws (+persp-sidebar--root ws))) names))
             ;; Parent = workspace with the deepest root strictly containing ours.
             (parents
              (mapcar
               (lambda (entry)
                 (let ((root (cdr entry)) best)
                   (dolist (other roots)
                     (let ((oroot (cdr other)))
                       (when (and root oroot
                                  (not (equal root oroot))
                                  (string-prefix-p oroot root)
                                  (> (length oroot) (length (or (cdr best) ""))))
                         (setq best other))))
                   (cons (car entry) (car best))))
               roots)))
        (erase-buffer)
        (cl-labels ((walk (ws depth)
                      (+persp-sidebar--insert-workspace
                       ws (alist-get ws roots nil nil #'equal) depth current)
                      (dolist (child names)
                        (when (equal (alist-get child parents nil nil #'equal) ws)
                          (walk child (1+ depth))))))
          (dolist (ws names)
            (unless (alist-get ws parents nil nil #'equal)
              (walk ws 0))))
        (goto-char (min pt (point-max)))))))

(defun +persp-sidebar--schedule (&rest _)
  (when (timerp +persp-sidebar--timer) (cancel-timer +persp-sidebar--timer))
  (setq +persp-sidebar--timer
        (run-with-idle-timer 0.15 nil #'+persp-sidebar--render)))

(defun +persp-sidebar--show (&rest _)
  (let ((sb (get-buffer-create +persp-sidebar-buffer-name)))
    (with-current-buffer sb
      (unless (derived-mode-p 'special-mode)
        (special-mode)
        (setq-local revert-buffer-function #'+persp-sidebar--render
                    mode-line-format nil
                    truncate-lines t)))
    (+persp-sidebar--render)
    (unless (get-buffer-window sb)
      (display-buffer-in-side-window
       sb `((side . left) (slot . 0)
            (window-width . ,+persp-sidebar-width)
            (preserve-size . (t . nil))
            (window-parameters . ((no-delete-other-windows . t)
                                  (no-other-window . t))))))))

(defun +persp-sidebar--on-activate (&rest _)
  ;; persp-mode restores each workspace's own window layout, which
  ;; drops the side window; put it back after the switch. Not on a
  ;; timer: one firing inside the `SPC p p' file prompt is undone when
  ;; the minibuffer exits (`read-minibuffer-restore-windows').
  (+persp-sidebar--show))

(define-minor-mode +persp-sidebar-mode
  "Sidebar listing all workspaces and their buffers."
  :global t
  (if +persp-sidebar-mode
      (progn
        (add-hook 'persp-activated-functions #'+persp-sidebar--on-activate)
        (add-hook 'persp-renamed-functions #'+persp-sidebar--schedule)
        (add-hook 'buffer-list-update-hook #'+persp-sidebar--schedule)
        (+persp-sidebar--show))
    (remove-hook 'persp-activated-functions #'+persp-sidebar--on-activate)
    (remove-hook 'persp-renamed-functions #'+persp-sidebar--schedule)
    (remove-hook 'buffer-list-update-hook #'+persp-sidebar--schedule)
    (when-let ((w (get-buffer-window +persp-sidebar-buffer-name)))
      (delete-window w))))

;; Claude Code state and title changes do not touch the buffer list.
(after! ghostel
  (add-hook 'ghostel-program-status-functions #'+persp-sidebar--schedule)
  (advice-add 'ghostel--update-title :after #'+persp-sidebar--schedule))

(defun +persp-sidebar/toggle ()
  "Turn the sidebar off when visible, otherwise show it."
  (interactive)
  (if (and +persp-sidebar-mode
           (not (get-buffer-window +persp-sidebar-buffer-name)))
      (+persp-sidebar--show)
    (+persp-sidebar-mode 'toggle)))

(map! :leader :desc "Workspace sidebar" "t W" #'+persp-sidebar/toggle)

;;; Keybinding cheatsheet: Org file in a right side window
;; j/k walk the headings in document order. Only the path from the
;; top-level heading to point stays open: each heading on it shows its
;; text and its child headings. l opens all, h folds all, q closes.
(defvar +cheatsheet-file (expand-file-name "cheatsheet.org" doom-user-dir))

(defvar-local +cheatsheet--started nil
  "Non-nil after the first heading is opened.")

(defun +cheatsheet--reveal ()
  "Fold all, then open each heading from the top level down to point."
  (org-overview)
  (org-back-to-heading t)
  (let (path)
    (save-excursion
      (while (progn (push (point) path) (org-up-heading-safe))))
    ;; Outermost first: unfolding a parent hides its children again.
    (save-excursion
      (dolist (pos path)
        (goto-char pos)
        (org-fold-show-children)
        (org-fold-show-entry)))))

(defun +cheatsheet/next ()
  "Open the next heading in document order."
  (interactive)
  (when-let ((pos (save-excursion
                    (if +cheatsheet--started
                        (outline-next-heading)
                      (goto-char (point-min))
                      (if (org-at-heading-p) (point) (outline-next-heading))))))
    (goto-char pos)
    (setq +cheatsheet--started t)
    (+cheatsheet--reveal)))

(defun +cheatsheet/previous ()
  "Open the previous heading in document order; before the first, fold all."
  (interactive)
  (when +cheatsheet--started
    (if-let ((pos (save-excursion (outline-previous-heading))))
        (progn (goto-char pos) (+cheatsheet--reveal))
      (goto-char (point-min))
      (org-overview)
      (setq +cheatsheet--started nil))))

(defun +cheatsheet/open-all ()
  (interactive)
  (org-fold-show-all))

(defun +cheatsheet/fold-all ()
  "Fold all and move to the top-level heading of point."
  (interactive)
  (org-overview)
  (when +cheatsheet--started
    (org-back-to-heading t)
    (while (org-up-heading-safe))))

(defun +cheatsheet/toggle ()
  "Close the cheatsheet when visible, otherwise open it folded and select it."
  (interactive)
  (let* ((buf (find-file-noselect +cheatsheet-file))
         (win (get-buffer-window buf)))
    (if win
        (delete-window win)
      (with-current-buffer buf
        (read-only-mode 1)
        ;; Hide =, ~, * around text; the face stays. This buffer only.
        (setq-local org-hide-emphasis-markers t)
        (font-lock-flush)
        (goto-char (point-min))
        (org-overview)
        (setq +cheatsheet--started nil)
        (pcase-dolist (`(,key . ,cmd)
                       '(("j" . +cheatsheet/next) ("<down>" . +cheatsheet/next)
                         ("k" . +cheatsheet/previous) ("<up>" . +cheatsheet/previous)
                         ("l" . +cheatsheet/open-all) ("<right>" . +cheatsheet/open-all)
                         ("h" . +cheatsheet/fold-all) ("<left>" . +cheatsheet/fold-all)
                         ("q" . +cheatsheet/toggle)))
          (evil-local-set-key 'normal (kbd key) cmd)))
      (select-window
       (display-buffer-in-side-window
        buf '((side . right) (slot . 0) (window-width . 45)
              (preserve-size . (t . nil))))))))

(map! :leader :desc "Keybinding cheatsheet" "t k" #'+cheatsheet/toggle)

;; SESSION PERSISTENCE
;; Workspaces, buffers and Claude Code sessions survive a restart.
(defun +claude--conversation-id (session)
  "Current Claude conversation ID of SESSION's CLI, or nil."
  ;; Claude Code keeps ~/.claude/sessions/<pid>.json current (undocumented).
  (when-let* ((pid (claude-code-ide-mcp-session-cli-pid session))
              (file (expand-file-name (format "~/.claude/sessions/%d.json" pid)))
              ((file-readable-p file)))
    (with-temp-buffer
      (insert-file-contents file)
      (alist-get 'sessionId (json-parse-buffer :object-type 'alist)))))

(defun +claude--persp-save (buf tag _vars)
  (when-let* ((session (bound-and-true-p claude-code-ide--session)))
    (list tag (buffer-name buf)
          `((dir . ,(claude-code-ide-mcp-session-project-dir session))
            (instance . ,(claude-code-ide-mcp-session-instance-name session))
            (id . ,(+claude--conversation-id session))))))

(defun +claude--persp-load (savelist &rest _)
  "Start the saved Claude session again, resuming its conversation."
  (let-alist (nth 2 savelist)
    (let ((name (nth 1 savelist)))
      ;; A buffer in several workspaces is saved once per workspace.
      (or (get-buffer name)
          (with-demoted-errors "Claude session restore failed: %S"
            (require 'claude-code-ide)
            (let* ((default-directory .dir)
                   ;; Claude writes no transcript for an empty conversation.
                   (resume (and .id (file-expand-wildcards
                                     (format "~/.claude/projects/*/%s.jsonl" .id))))
                   (claude-code-ide-cli-extra-flags
                    (if resume
                        (concat claude-code-ide-cli-extra-flags " --resume " .id)
                      claude-code-ide-cli-extra-flags))
                   (current-prefix-arg (and .instance t)))
              (cl-letf (((symbol-function 'claude-code-ide--read-instance-name)
                         (lambda (&rest _) .instance))
                        ;; Displaying it would add it to the workspace
                        ;; that is current during the load.
                        ((symbol-function 'claude-code-ide--display-buffer-in-side-window)
                         #'ignore))
                (claude-code-ide--start-session))
              (get-buffer name)))))))

(after! persp-mode
  (persp-def-buffer-save/load
   :mode 'ghostel-mode :tag-symbol 'def-claude-code-buffer
   :save-function #'+claude--persp-save
   :load-function #'+claude--persp-load)
  ;; persp-mode saves after the `kill-emacs-hook' entries that kill the
  ;; Claude processes and buffers; save before them instead.
  (add-hook 'kill-emacs-hook
            (defun +workspaces-save-early-h ()
              (when persp-mode
                (persp-asave-on-exit nil)
                (setq persp-auto-save-opt 0)))
            -90))

(add-hook 'window-setup-hook
          (defun +workspaces-restore-session-h ()
            (doom/quickload-session t)
            (+persp-sidebar-mode +1)))

;; AUTO CHANGE KEYBOARD LAYOUT ON INSERT MODE
;; Keyboard layouts:
;;      0 Portuguese (Brazil, IBM/Lenovo ThinkPad)
;;      1 English (US)
;;      2 English (US, intl., with dead keys)
;; (defun niri-set-layout (idx) (shell-command-to-string (concat "niri msg action switch-layout " idx)))
;; (defun niri-get-layout () (string-trim (shell-command-to-string "niri msg -j keyboard-layouts | jq .current_idx")))
;; (defvar niri-current-idx nil)
;; (add-hook
;;  'evil-insert-state-entry-hook
;;  (lambda ()
;;    (when (string-equal "2" (setq niri-current-idx (niri-get-layout)))
;;      (niri-set-layout "1"))
;;    )
;;  )

;; (add-hook
;;  'evil-insert-state-exit-hook
;;  (lambda ()
;;    (when niri-current-idx
;;      (niri-set-layout niri-current-idx))
;;    )
;;  )

;; LOCAL OVERRIDES
;; Machine-specific config, not versioned (see .gitignore). Loaded last.
(load (expand-file-name "local.el" doom-user-dir) 'noerror)
