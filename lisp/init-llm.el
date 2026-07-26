;;; gptel configuration
(require-package 'gptel)

;; (gptel-make-ollama "Ollama"             ;Any name of your choosing
;;   :host "localhost:11434" ;Where it's running
;;   :stream t               ;Stream responses
;;   :models '("llama3:latest", "llama3:text"))          ;List of models

;; (setq
;;  gptel-model "gemma4:26b"
;;  gptel-backend (gptel-make-ollama "Ollama"
;;                  :host "localhost:11434"
;;                  :stream t
;;                  :models '(gemma4:26b qwen3.5:35b)))

(setq gptel-model "gemma-4-31b-it-8bit"
      gptel-backend (gptel-make-openai "oMLX"
                      :host "localhost:8000"
                      :protocol "http"
                      :key "6666"
                      :endpoint "/v1/chat/completions"
                      :stream t
                      :models '(gemma-4-31b-it-8bit gemma-4-31b-it-4bit)))

(setq gptel-default-mode 'org-mode)

;; Customize the buffer for gptel
;; (add-hook 'gptel-mode-hook 'turn-on-visual-line-mode)
(add-hook 'gptel-mode-hook
          (lambda ()
            (setq-local truncate-lines nil)
            (setq-local word-wrap t)
            (setq-local line-spacing 0.2)
            (flyspell-mode 1)
            (turn-on-visual-line-mode)
            ))

;; Move cursor to the next prompt
(add-hook 'gptel-post-response-functions 'gptel-end-of-response)



;; Claude Code configuration
(require-package 'vterm)

(use-package claude-code-ide
  :vc (:url "https://github.com/manzaltu/claude-code-ide.el" :rev :newest)
  :bind ("C-c C-'" . claude-code-ide-menu) ; Set your favorite keybinding
  :config
  (claude-code-ide-emacs-tools-setup) ; Optionally enable Emacs MCP tools
  :custom
  (claude-code-ide-window-width 80)
  (claude-code-ide-terminal-backend 'vterm)
  (claude-code-ide-vterm-render-delay 0.01)
  (claude-code-ide-focus-on-open t))

;;; Custom MCP Tool Extension: ivy-bibtex PDF locator
(defun get-bibtex-pdf-path (entry)
  "Return the absolute file path of the PDF for ENTRY as a string.
Returns nil if no PDF is found."
  (let ((paths (bibtex-completion-find-pdf entry)))
    (if (and paths (listp paths))
        (expand-file-name (car paths))
      (progn
        (message "No PDF found for paper entry: %s" entry)
        nil))))

(defun claude-code-ide-mcp-find-paper-path (entry)
  "MCP Tool: Find the local PDF path for a given BibTeX entry.

MCP Parameters:
  entry - BibTeX entry to search for (e.g. \"Yim-polybot-icra-2000\")"
  ;; Ensure we return a string for the LLM, even on failure
  (message "MCP Tool triggered with paper entry: %s" entry)
  (let ((path (get-bibtex-pdf-path entry)))
    (if (and path (file-exists-p path))
        ;; `(:content [(:type "text" :text ,path)])
        path
      (format "Error: No PDF found for paper entry '%s'. Ensure it is in your bibtex-completion-library-path." entry))))

;;; Custom MCP Tool Extension: org-roam-bibtex note creator
(defun claude-code-ide-mcp-create-paper-note (&optional citekey)
  "MCP Tool: Create an org-roam note for a BibTeX paper.

CITEKEY is taken from the active region; the optional argument is used
as a fallback.  The flow is:
  1. Start a capture for CITEKEY through the same code path as
     `orb-insert-link' (so the \"r\" template is preformatted with
     BibTeX fields exactly as that command produces).
  2. Finalize the resulting capture buffer to save the note and close
     the capture.
  3. Reopen the saved note in the current window.

MCP Parameters:
  citekey - optional BibTeX citekey; falls back to the Emacs region when omitted"
  (require 'org-roam-bibtex)
  (require 'bibtex-completion)
  (let* ((region-key (when (use-region-p)
                       (string-trim
                        (buffer-substring-no-properties
                         (region-beginning) (region-end)))))
         (key (or (and region-key (not (string-empty-p region-key)) region-key)
                  (and citekey  (not (string-empty-p citekey))  citekey))))
    (message "MCP Tool create-paper-note triggered with citekey: %s" key)
    (cond
     ((not key)
      "Error: No citekey provided and no active region in the current buffer.")
     ((not (assoc "r" org-roam-capture-templates))
      "Error: No \"r\" template found in `org-roam-capture-templates'.")
     ((not (bibtex-completion-get-entry key))
      (format "Error: No BibTeX entry found for citekey '%s'." key))
     (t
      (condition-case err
          (let* (;; Warm bibtex-completion cache (otherwise the
                 ;; preformat step has no data to substitute).
                 (_ (bibtex-completion-candidates))
                 (_ (orb-make-notes-cache))
                 (existing (orb-note-exists-p key))
                 (note-file (and existing (org-roam-node-file existing))))
            (if existing
                ;; Note already exists — just open it.
                (progn
                  (pop-to-buffer-same-window (find-file-noselect note-file))
                  (format "Opened existing org-roam note for citekey '%s'." key))
              ;; --- 1. Capture --------------------------------------------
              (let* ((scratch (generate-new-buffer " *orb-mcp-scratch*"))
                     ;; Restrict capture to the "r" template so orb won't
                     ;; prompt for a template choice.
                     (org-roam-capture-templates
                      (list (assoc "r" org-roam-capture-templates))))
                (unwind-protect
                    (with-current-buffer scratch
                      (org-mode)
                      ;; Same code path as `orb-insert-link' after the user
                      ;; selects a candidate.  Runs in a writable buffer so
                      ;; the link-insertion finalize hook doesn't error.
                      (orb-insert-edit-note key))
                  ;; --- 2. Finalize the capture buffer --------------------
                  (let ((cap-buf (cl-find-if
                                  (lambda (b)
                                    (buffer-local-value 'org-capture-mode b))
                                  (buffer-list))))
                    (when cap-buf
                      (with-current-buffer cap-buf
                        (let ((kill-buffer-query-functions nil))
                          (org-capture-finalize)))))
                  (when (buffer-live-p scratch) (kill-buffer scratch))))
              ;; --- 3. Reopen the note ------------------------------------
              (let ((file (expand-file-name
                           (format "references/%s.org" key)
                           org-roam-directory)))
                (when (file-exists-p file)
                  (when (fboundp 'org-roam-db-update-file)
                    (org-roam-db-update-file file))
                  (pop-to-buffer-same-window (find-file-noselect file))))
              (format "Created org-roam note for citekey '%s'." key)))
        (error (format "Error creating note for citekey '%s': %s"
                       key (error-message-string err))))))))

;;; Custom MCP Tool Extension: fetch linked notes through org-roam
(defun claude-code-ide-mcp--roam-format-node (node)
  "Format an org-roam NODE as a single-line summary string."
  (format "  - %s [id:%s] (%s)"
          (org-roam-node-title node)
          (org-roam-node-id node)
          (org-roam-node-file node)))

(defun claude-code-ide-mcp-get-linked-notes (identifier)
  "MCP Tool: Return backlinks and forward links of an org-roam node.
IDENTIFIER is matched first as an org-roam node ID, then as a title or alias.

MCP Parameters:
  identifier - an org-roam node ID, title, or alias"
  (require 'org-roam)
  (message "MCP Tool get-linked-notes triggered with identifier: %s" identifier)
  (let ((node (or (ignore-errors (org-roam-node-from-id identifier))
                  (ignore-errors (org-roam-node-from-title-or-alias identifier)))))
    (if (not node)
        (format "Error: No org-roam node found for identifier '%s'." identifier)
      (let* ((id (org-roam-node-id node))
             (backlinks (org-roam-backlinks-get node))
             (forward-rows (org-roam-db-query
                            [:select :distinct [dest] :from links
                                     :where (= source $s1) :and (= type "id")]
                            id))
             (forward-nodes (delq nil
                                  (mapcar (lambda (row)
                                            (org-roam-node-from-id (car row)))
                                          forward-rows))))
        (format "Node: %s [id:%s]\nFile: %s\n\nBacklinks (%d):\n%s\n\nForward links (%d):\n%s"
                (org-roam-node-title node) id (org-roam-node-file node)
                (length backlinks)
                (if backlinks
                    (mapconcat (lambda (bl)
                                 (claude-code-ide-mcp--roam-format-node
                                  (org-roam-backlink-source-node bl)))
                               backlinks "\n")
                  "  (none)")
                (length forward-nodes)
                (if forward-nodes
                    (mapconcat #'claude-code-ide-mcp--roam-format-node
                               forward-nodes "\n")
                  "  (none)"))))))

;;; Custom MCP Tool Extension: ivy-bibtex BibTeX entry locator
(defun emacs-mcp-get-bibtex-entry (citekey)
  "MCP Tool: Return the BibTeX entry for CITEKEY as formatted text.

Uses the same `bibtex-completion' backend as ivy-bibtex, so it searches
across all files in `bibtex-completion-bibliography'.

MCP Parameters:
  citekey - BibTeX citekey to look up (e.g. \"Yim-polybot-icra-2000\")"
  (require 'bibtex-completion)
  (message "MCP Tool get-bibtex-entry triggered with citekey: %s" citekey)
  (if (or (null citekey) (string-empty-p citekey))
      "Error: No citekey provided."
    ;; `bibtex-completion-get-entry' reuses the parsed candidate cache, so it
    ;; warms it on first use the same way the other tools rely on.
    (let ((entry (ignore-errors (bibtex-completion-get-entry citekey))))
      (if (not entry)
          (format "Error: No BibTeX entry found for citekey '%s'. Ensure it is in your bibtex-completion-bibliography." citekey)
        (let ((type   (or (bibtex-completion-get-value "=type=" entry) "misc"))
              (key    (or (bibtex-completion-get-value "=key=" entry) citekey))
              ;; Drop bibtex-completion's meta fields (=type=, =key=, =has-pdf=,
              ;; =has-note=); keep only real BibTeX fields.
              (fields (cl-remove-if (lambda (f) (string-prefix-p "=" (car f)))
                                    entry)))
          (concat (format "@%s{%s,\n" type key)
                  (mapconcat (lambda (f) (format "  %s = {%s}" (car f) (cdr f)))
                             fields ",\n")
                  "\n}"))))))

;;; Custom MCP Tool Extension: find org-roam node by org-roam node ref
(defun emacs-mcp-find-roam-node-by-ref (ref)
  "MCP Tool: Find the org-roam node associated with a REF.

Resolves REF against org-roam's ref index via `org-roam-node-from-ref',
which expects a typed ref (\"type:path\").  REF may therefore be a fully
typed ref such as \"cite:Bonardi-cpg-locomotion-rss-2014\" or
\"@Bonardi-cpg-locomotion-rss-2014\", or a URL like \"https://example.com\".
As a convenience, a bare BibTeX citekey (no type prefix) is retried as a
\"cite:\" ref.  Returns the node's title, ID, and file path, or an error
string when no note exists.

MCP Parameters:
  ref - a typed org-roam ref (e.g. \"cite:Bonardi-cpg-locomotion-rss-2014\"),
        a URL, or a bare BibTeX citekey"
  (require 'org-roam)
  (message "MCP Tool find-roam-node-by-ref triggered with ref: %s" ref)
  (if (or (null ref) (string-empty-p ref))
      "Error: No ref provided."
    (let* ((ref (string-trim ref))
           (node (or (ignore-errors (org-roam-node-from-ref ref))
                     ;; Bare citekey (no "type:" prefix, no "@"): treat as cite.
                     (ignore-errors (org-roam-node-from-ref (concat "cite:" ref))))))
      (if (not node)
          (format "Error: No org-roam node found for ref '%s'." ref)
        (format "Node: %s [id:%s]\nFile: %s"
                (org-roam-node-title node)
                (org-roam-node-id node)
                (org-roam-node-file node))))))

;;; Custom MCP Tool Extension: find org-roam node by paper title
(defun emacs-mcp-find-roam-node-by-title (title)
  "MCP Tool: Find org-roam node(s) whose title or alias matches TITLE.

Searches the same node candidates `org-roam-node-find' offers (via
`org-roam-node-list').  Prefers exact, case-insensitive title/alias matches;
falls back to case-insensitive substring matches on the title.  Returns one
line per match (title, ID, file), or an error string when none match.

MCP Parameters:
  title - full or partial paper title to search for"
  (require 'org-roam)
  (message "MCP Tool find-roam-node-by-title triggered with title: %s" title)
  (let ((query (and title (string-trim title))))
    (if (or (null query) (string-empty-p query))
        "Error: No title provided."
      (let* ((nodes (org-roam-node-list))
             (exact (cl-remove-if-not
                     (lambda (n)
                       (cl-some (lambda (s) (string-equal-ignore-case s query))
                                (cons (org-roam-node-title n)
                                      (org-roam-node-aliases n))))
                     nodes))
             (matches (or exact
                          (cl-remove-if-not
                           (lambda (n)
                             (string-search (downcase query)
                                            (downcase (org-roam-node-title n))))
                           nodes))))
        (if (not matches)
            (format "Error: No org-roam node found matching title '%s'." query)
          (let ((shown (seq-take matches 25)))
            (concat
             (format "%d match(es) for '%s':\n" (length matches) query)
             (mapconcat #'claude-code-ide-mcp--roam-format-node shown "\n")
             (when (> (length matches) 25)
               (format "\n  ... (%d more; refine the title)"
                       (- (length matches) 25))))))))))

;;; Custom MCP Tool Extension: projectile project file finder
(defun emacs-mcp-projectile-find-file (filename &optional directory)
  "MCP Tool: Find files matching FILENAME in a projectile project.

Searches the project's tracked files (respecting .gitignore etc., the same
list `projectile-find-file' offers) for those whose path contains FILENAME,
case-insensitively.  Returns matching absolute paths, one per line.

DIRECTORY selects which project to search; when omitted, the project is
inferred from Emacs's current `default-directory'.  This matters for
agent-shell agents, which should pass their working directory.

MCP Parameters:
  filename  - substring to match against project file paths (e.g. \"init-llm\")
  directory - optional path inside the project to search"
  (require 'projectile)
  (message "MCP Tool projectile-find-file triggered with filename: %s dir: %s"
           filename directory)
  (let* ((default-directory
          (if (and directory (not (string-empty-p directory)))
              (file-name-as-directory (expand-file-name directory))
            default-directory))
         (root (ignore-errors (projectile-project-root))))
    (cond
     ((not root)
      (format "Error: %s is not inside a projectile project."
              (abbreviate-file-name default-directory)))
     (t
      (let* ((files (projectile-project-files root))
             (matches (if (and filename (not (string-empty-p filename)))
                          (let ((needle (downcase filename)))
                            (cl-remove-if-not
                             (lambda (f) (string-search needle (downcase f)))
                             files))
                        files)))
        (if matches
            (mapconcat (lambda (f) (expand-file-name f root)) matches "\n")
          (format "No files matching '%s' in project %s."
                  filename (abbreviate-file-name root))))))))



(require 'claude-code-ide)

;; (setq claude-code-ide-cli-debug t)
;; (setq claude-code-ide-debug t)

(claude-code-ide-make-tool
 :function #'claude-code-ide-mcp-find-paper-path
 :name "claude-code-ide-mcp-find-paper-path"
 :description "Locate the absolute file path of a research paper PDF on the local system given its BibTeX entry (e.g., 'Yim-polybot-icra-2000'). Use this tool whenever a BibTeX entry is mentioned to find, read, or locate a PDF."
 :args '((:name "entry"
                :type string
                :description "BibTeX entry to search for")))

(claude-code-ide-make-tool
 :function #'emacs-mcp-get-bibtex-entry
 :name "emacs-mcp-get-bibtex-entry"
 :description "Return the full BibTeX entry (type, key, and all fields) for a given BibTeX citekey (e.g., 'Yim-polybot-icra-2000'), searched across the user's bibliography via ivy-bibtex's bibtex-completion backend. Use this to inspect a paper's metadata such as title, authors, year, venue, or DOI."
 :args '((:name "citekey"
                :type string
                :description "BibTeX citekey to look up")))

(claude-code-ide-make-tool
 :function #'emacs-mcp-find-roam-node-by-citekey
 :name "emacs-mcp-find-roam-node-by-citekey"
 :description "Find the org-roam node (note) associated with a BibTeX citekey (e.g., 'Bonardi-cpg-locomotion-rss-2014'), via the citekey-to-note link recorded by org-roam-bibtex. Returns the node's title, ID, and file path. Use the returned ID with the linked-notes tool to explore related notes."
 :args '((:name "citekey"
                :type string
                :description "BibTeX citekey to look up")))

(claude-code-ide-make-tool
 :function #'emacs-mcp-find-roam-node-by-title
 :name "emacs-mcp-find-roam-node-by-title"
 :description "Find org-roam node(s) by full or partial paper title. Searches the same candidates org-roam-node-find offers, preferring exact title/alias matches and falling back to case-insensitive substring matches. Returns matching nodes' titles, IDs, and file paths. Use a returned ID with the linked-notes tool to explore related notes."
 :args '((:name "title"
                :type string
                :description "Full or partial paper title to search for")))

(claude-code-ide-make-tool
 :function #'emacs-mcp-projectile-find-file
 :name "emacs-mcp-projectile-find-file"
 :description "Find files in the current Projectile project whose path contains the given substring (case-insensitive), returning matching absolute paths. Searches the project's tracked files. Optionally pass a directory inside the project to select which project to search."
 :args '((:name "filename"
                :type string
                :description "Substring to match against project file paths (e.g. \"init-llm\")")
         (:name "directory"
                :type string
                :description "Optional path inside the project to search; defaults to the current project"
                :optional t)))

(claude-code-ide-make-tool
 :function #'claude-code-ide-mcp-create-paper-note
 :name "claude-code-ide-mcp-create-paper-note"
 :description "Create or visit an org-roam note for a research paper using `orb-insert-link' from org-roam-bibtex. The citekey is taken from the currently selected region in Emacs; the optional citekey argument is used as a fallback when no region is active."
 :args '((:name "citekey"
                :type string
                :description "Optional BibTeX citekey fallback if no region is selected"
                :optional t)))

(claude-code-ide-make-tool
 :function #'claude-code-ide-mcp-get-linked-notes
 :name "claude-code-ide-mcp-get-linked-notes"
 :description "Given an org-roam node identifier (node ID, or a title/alias), return its backlinks (notes linking to it) and forward links (notes it links to). Useful for exploring related notes around a topic."
 :args '((:name "identifier"
                :type string
                :description "An org-roam node ID, title, or alias")))


;;; agent-shell configurations

(require-package 'agent-shell)
(require 'agent-shell)

(setq agent-shell-anthropic-authentication
      (agent-shell-anthropic-make-authentication :login t))
(setq agent-shell-openai-authentication
      (agent-shell-openai-make-authentication :api-key "OMLX_API_KEY"))

;;; Emacs MCP tools over stdio (available to every agent-shell agent)
;;
;; `claude-code-ide' only exposes the tools above to its own vterm Claude
;; session (over an HTTP server it manages).  To make the same tools usable by
;; *all* ACP agents (Claude Code, Codex, Gemini, ...) we re-register them with
;; `mcp-server-lib', which serves them over the universally-supported MCP stdio
;; transport: each agent spawns `emacs-mcp-stdio.sh', which relays JSON-RPC into
;; this running Emacs via emacsclient.

(require-package 'mcp-server-lib)
(require 'mcp-server-lib)
(require 'mcp-server-lib-commands)
(require 'server)

;; emacsclient -- used by the stdio bridge -- needs a running Emacs server.
(unless (server-running-p) (server-start))

(defun init-llm--mcp-stdio-script ()
  "Return the path to the mcp-server-lib stdio bridge, installing/refreshing it.
The script ships with the package; copy it into
`mcp-server-lib-install-directory' (defaults to `user-emacs-directory')
when missing or stale."
  (let ((target (expand-file-name "emacs-mcp-stdio.sh"
                                  mcp-server-lib-install-directory))
        (source (let ((lib (locate-library "mcp-server-lib")))
                  (and lib (expand-file-name "emacs-mcp-stdio.sh"
                                             (file-name-directory lib))))))
    (when (and source (file-exists-p source)
               (or (not (file-exists-p target))
                   (file-newer-than-file-p source target)))
      (copy-file source target t)
      (set-file-modes target #o755))
    target))

(defun init-llm--mcp-bridge-env ()
  "Return the environment alist for the stdio MCP bridge.
Agents such as Codex spawn stdio servers with a stripped environment that
does not inherit Emacs's, so an empty PATH would leave `emacsclient'
unfindable.  Pass an explicit PATH (with emacsclient's directory prepended)
plus HOME."
  (let* ((client (executable-find "emacsclient"))
         (dir (and client (directory-file-name (file-name-directory client))))
         (path (or (getenv "PATH") "/usr/bin:/bin"))
         (full-path (if (and dir (not (member dir (split-string path path-separator))))
                        (concat dir path-separator path)
                      path)))
    (delq nil
          (list `((name . "PATH") (value . ,full-path))
                (when (getenv "HOME")
                  `((name . "HOME") (value . ,(getenv "HOME"))))))))

;; Register the research-note tools under the "emacs" server id.  Unregister
;; first so re-evaluating this file replaces the entries instead of inflating
;; their reference counts.
(ignore-errors (mcp-server-lib-unregister-server "emacs"))
(mcp-server-lib-register-server
 :id "emacs"
 :instructions
 "Tools for the user's research notes: locate paper PDFs by BibTeX entry,
create or visit org-roam paper notes, and explore the links around a note."
 :tools
 (list
  (list #'claude-code-ide-mcp-find-paper-path
        :id "find-paper-path"
        :description "Locate the absolute file path of a research paper PDF on the local system given its BibTeX entry (e.g. 'Yim-polybot-icra-2000'). Use whenever a BibTeX entry is mentioned to find, read, or locate a PDF."
        :read-only t)
  (list #'claude-code-ide-mcp-create-paper-note
        :id "create-paper-note"
        :description "Create or visit an org-roam note for a research paper using org-roam-bibtex. The citekey is taken from the current Emacs region; the optional citekey argument is a fallback when no region is active.")
  (list #'claude-code-ide-mcp-get-linked-notes
        :id "get-linked-notes"
        :description "Given an org-roam node identifier (node ID, title, or alias), return its backlinks and forward links. Useful for exploring related notes around a topic."
        :read-only t)
  (list #'emacs-mcp-get-bibtex-entry
        :id "get-bibtex-entry"
        :description "Return the full BibTeX entry (type, key, and all fields) for a given BibTeX citekey (e.g. 'Yim-polybot-icra-2000'), searched across the user's bibliography via ivy-bibtex's bibtex-completion backend. Use to inspect a paper's metadata such as title, authors, year, venue, or DOI."
        :read-only t)
  (list #'emacs-mcp-find-roam-node-by-ref
        :id "find-roam-node-by-ref"
        :description "Find the org-roam node (note) associated with a ref (e.g. 'Bonardi-cpg-locomotion-rss-2014'), via the link recorded by org-roam. Returns the node's title, ID, and file path. Use the returned ID with get-linked-notes to explore related notes."
        :read-only t)
  (list #'emacs-mcp-find-roam-node-by-title
        :id "find-roam-node-by-title"
        :description "Find org-roam node(s) by full or partial paper title. Searches the same candidates org-roam-node-find offers, preferring exact title/alias matches and falling back to case-insensitive substring matches. Returns matching nodes' titles, IDs, and file paths. Use a returned ID with get-linked-notes to explore related notes."
        :read-only t)
  (list #'emacs-mcp-projectile-find-file
        :id "projectile-find-file"
        :description "Find files in a Projectile project whose path contains the given substring (case-insensitive), returning matching absolute paths. Pass the agent's working directory as 'directory' to select which project to search."
        :read-only t)))

;; `mcp-server-lib-start' errors when already running, which would abort this
;; file on reload, so guard on the running flag.
(unless mcp-server-lib--running (mcp-server-lib-start))

;; Point every agent at the stdio bridge.  `--socket' targets this Emacs's
;; server socket so emacsclient reaches the right instance.
(setq agent-shell-mcp-servers
      `(((name . "emacs")
         (command . ,(init-llm--mcp-stdio-script))
         (args . (,@(when (and server-socket-dir server-name)
                      (list (format "--socket=%s"
                                    (expand-file-name server-name
                                                      server-socket-dir))))
                  "--server-id=emacs"))
         (env . ,(init-llm--mcp-bridge-env)))))


;; fork meta-agent-shell to site-lisp
(defun init-llm--meta-agent-shell-start-function (_arg &optional buffer-name)
  "Adapter so `meta-agent-shell' can drive current upstream `agent-shell'.

meta-agent-shell calls its start function as (ARG BUFFER-NAME); the
upstream `agent-shell' command only accepts an optional prefix arg, hence
the wrong-number-of-arguments error.  _ARG is accepted for API
compatibility but ignored: the session starts in `default-directory',
which meta-agent-shell has already bound to the target project.

Routing through `agent-shell-start' (rather than the `agent-shell' DWIM
command) is required so meta-agent-shell's :around advice injects the
pending outgoing-request-decorator carrying the dispatcher instructions."
  (let* ((config (or (agent-shell--auto-preferred-config)
                     (agent-shell-select-config :prompt "Start new agent: ")
                     (error "No agent config found")))
         (shell-buffer (agent-shell-start :config config)))
    (when (and buffer-name (buffer-live-p shell-buffer))
      (shell-maker-set-buffer-name shell-buffer buffer-name))
    (pop-to-buffer shell-buffer)
    shell-buffer))

(use-package meta-agent-shell
  :after agent-shell
  :config
  (setq meta-agent-shell-heartbeat-file "~/heartbeat.org")
  (setq meta-agent-shell-start-function
        #'init-llm--meta-agent-shell-start-function)
  (setq meta-agent-shell-start-function-args nil)
  )

(provide 'init-llm)
