classdef LoadsolAnalyzer < handle
%LOADSOLANALYZER  Single-trial loadsol insole analysis app (MATLAB version of the web app).
%   LoadsolAnalyzer           opens the app
%   app = LoadsolAnalyzer;    keeps a handle (app.Records, app.openFiles(...), app.CurrentResult)
%
%   Open loadsol / loadapp .txt exports (one or both feet) and see, per foot:
%   median / mean / SD / max step peak, median of step average force, average total force,
%   heel / mid / front averages and median peaks, contact and stride time, impulse,
%   whole-recording stats, L-R symmetry, a force-vs-time plot, step peaks, section bars and
%   every detected step. Results can be saved, searched, renamed, deleted and compared.
%   Saved results live in Documents\LoadsolAnalyzer\LoadsolResults.mat.
%   The numbers come from loadsolAnalyze.m, which matches the web app exactly.

    properties (Constant)
        Defaults = struct('thr', 20, 'minContact', 0.15, 'minGap', 0.05, 'maxContact', 2.0)
        ColorL = [0.145 0.388 0.922]
        ColorR = [0.851 0.282 0.059]
        ZoneColors = [0.486 0.227 0.929; 0.051 0.580 0.533; 0.792 0.541 0.016]   % heel, mid, front
        Ok = [0.082 0.502 0.239]
        Warn = [0.706 0.325 0.035]
    end

    properties
        Settings
        Records = {}            % saved results (newest first)
        Opened = struct('id', {}, 'fileName', {}, 'path', {}, 'text', {}, 'result', {}, 'err', {})
        Current = struct('kind', '', 'id', '')
        CurrentResult = []
        StoreFile
    end

    properties (SetAccess = private)
        Figure
        % sidebar
        OpenList, SavedList, SearchField, StorageLabel, CompareBtn, DeleteBtn
        % header
        NameField, SaveBtn, CloseBtn, RenameBtn, InfoLabel, StatusLabel
        % tabs
        Tabs, SummaryTab, TraceTab, PeaksTab, ZonesTab, StepsTab, CompareTab
        SummaryTable, SummaryNote, ZonesCheck, ShowLeftCheck, ShowRightCheck, TraceAxes, PeaksAxes, ZonesAxes, ZonesNote
        StepLabels, StepTables, CompareTable, CompareAxes, CompareNote
    end

    % =================================================================== construction
    methods
        function app = LoadsolAnalyzer(varargin)
            p = inputParser; p.addParameter('Visible', 'on'); p.addParameter('StoreFile', '');
            p.parse(varargin{:});
            app.StoreFile = p.Results.StoreFile;
            if isempty(app.StoreFile)
                app.StoreFile = fullfile(getenv('USERPROFILE'), 'Documents', 'LoadsolAnalyzer', 'LoadsolResults.mat');
            end
            app.Settings = app.Defaults;
            app.loadStore();
            app.buildUI(p.Results.Visible);
            app.refreshLists();
            app.showEmpty();
            if nargout == 0, clear app; end
        end

        function delete(app)
            if ~isempty(app.Figure) && isvalid(app.Figure), delete(app.Figure); end
        end
    end

    methods (Access = private)
        function buildUI(app, visible)
            app.Figure = uifigure('Name', 'Loadsol Analyzer', 'Position', [80 60 1360 860], 'Visible', visible, ...
                'CloseRequestFcn', @(~, ~) delete(app));
            root = uigridlayout(app.Figure, [2 1], 'RowHeight', {36, '1x'}, 'Padding', [8 8 8 8], 'RowSpacing', 6);

            % toolbar
            bar = uigridlayout(root, [1 4], 'ColumnWidth', {140, 120, '1x', 'fit'}, 'Padding', [0 0 0 0]);
            uibutton(bar, 'Text', 'Open .txt files', 'FontWeight', 'bold', 'BackgroundColor', [0.145 0.388 0.922], ...
                'FontColor', [1 1 1], 'ButtonPushedFcn', @(~, ~) app.openDialog());
            uibutton(bar, 'Text', 'Step settings', 'ButtonPushedFcn', @(~, ~) app.settingsDialog());
            uilabel(bar, 'Text', '');
            app.StatusLabel = uilabel(bar, 'Text', '', 'FontColor', [0.37 0.42 0.48], 'HorizontalAlignment', 'right');

            body = uigridlayout(root, [1 2], 'ColumnWidth', {300, '1x'}, 'Padding', [0 0 0 0], 'ColumnSpacing', 10);

            % sidebar
            side = uigridlayout(body, [9 1], 'RowHeight', {18, 110, 22, 18, 26, '1x', 26, 34, 26}, 'Padding', [0 0 0 0], 'RowSpacing', 4);
            uilabel(side, 'Text', 'OPENED FILES (not saved yet)', 'FontWeight', 'bold', 'FontColor', [0.37 0.42 0.48], 'FontSize', 11);
            app.OpenList = uilistbox(side, 'Items', {}, 'ValueChangedFcn', @(~, ~) app.onOpenSelect());
            uilabel(side, 'Text', '');
            uilabel(side, 'Text', 'SAVED RESULTS', 'FontWeight', 'bold', 'FontColor', [0.37 0.42 0.48], 'FontSize', 11);
            app.SearchField = uieditfield(side, 'text', 'Placeholder', 'Search name, comment, file', ...
                'ValueChangingFcn', @(~, e) app.refreshSaved(e.Value));
            app.SavedList = uilistbox(side, 'Items', {}, 'Multiselect', 'on', 'ValueChangedFcn', @(~, ~) app.onSavedSelect());
            btns = uigridlayout(side, [1 2], 'Padding', [0 0 0 0], 'ColumnSpacing', 6);
            app.CompareBtn = uibutton(btns, 'Text', 'Compare selected', 'Enable', 'off', 'ButtonPushedFcn', @(~, ~) app.showCompare(), ...
                'Tooltip', 'Ctrl+click two or more saved results');
            app.DeleteBtn = uibutton(btns, 'Text', 'Delete', 'FontColor', [0.75 0.22 0.17], 'Enable', 'off', 'ButtonPushedFcn', @(~, ~) app.deleteSelected());
            app.StorageLabel = uilabel(side, 'Text', '', 'FontSize', 11, 'FontColor', [0.37 0.42 0.48], 'WordWrap', 'on');
            uibutton(side, 'Text', 'Open storage folder', 'ButtonPushedFcn', @(~, ~) app.openStoreFolder());

            % main area
            main = uigridlayout(body, [3 1], 'RowHeight', {30, 'fit', '1x'}, 'Padding', [0 0 0 0], 'RowSpacing', 6);
            head = uigridlayout(main, [1 4], 'ColumnWidth', {'1x', 110, 90, 90}, 'Padding', [0 0 0 0]);
            app.NameField = uieditfield(head, 'text', 'FontWeight', 'bold', 'FontSize', 14);
            app.SaveBtn = uibutton(head, 'Text', 'Save result', 'FontWeight', 'bold', 'ButtonPushedFcn', @(~, ~) app.saveCurrent());
            app.RenameBtn = uibutton(head, 'Text', 'Rename', 'ButtonPushedFcn', @(~, ~) app.renameCurrent());
            app.CloseBtn = uibutton(head, 'Text', 'Close', 'ButtonPushedFcn', @(~, ~) app.closeCurrent());
            app.InfoLabel = uilabel(main, 'Text', '', 'Interpreter', 'html', 'WordWrap', 'on', 'VerticalAlignment', 'top');

            app.Tabs = uitabgroup(main);
            app.SummaryTab = uitab(app.Tabs, 'Title', 'Summary');
            g = uigridlayout(app.SummaryTab, [2 1], 'RowHeight', {'1x', 22});
            app.SummaryTable = uitable(g, 'RowName', {}, 'ColumnSortable', false);
            app.SummaryNote = uilabel(g, 'Text', '', 'FontColor', [0.37 0.42 0.48], 'FontSize', 11);

            app.TraceTab = uitab(app.Tabs, 'Title', 'Force vs time');
            g = uigridlayout(app.TraceTab, [2 1], 'RowHeight', {22, '1x'});
            opts = uigridlayout(g, [1 4], 'ColumnWidth', {'fit', 70, 70, 'fit'}, 'Padding', [0 0 0 0], 'ColumnSpacing', 12);
            uilabel(opts, 'Text', 'Show:', 'FontWeight', 'bold');
            app.ShowLeftCheck = uicheckbox(opts, 'Text', 'Left', 'Value', true, 'FontColor', app.ColorL, 'FontWeight', 'bold', ...
                'ValueChangedFcn', @(~, ~) app.drawTrace(), 'Tooltip', 'Show or hide the left foot on this graph');
            app.ShowRightCheck = uicheckbox(opts, 'Text', 'Right', 'Value', true, 'FontColor', app.ColorR, 'FontWeight', 'bold', ...
                'ValueChangedFcn', @(~, ~) app.drawTrace(), 'Tooltip', 'Show or hide the right foot on this graph');
            app.ZonesCheck = uicheckbox(opts, 'Text', 'Heel / mid / front (dashed = right foot)', 'ValueChangedFcn', @(~, ~) app.drawTrace());
            app.TraceAxes = uiaxes(g);

            app.PeaksTab = uitab(app.Tabs, 'Title', 'Peak force per step');
            g = uigridlayout(app.PeaksTab, [1 1]); app.PeaksAxes = uiaxes(g);

            app.ZonesTab = uitab(app.Tabs, 'Title', 'Force by section');
            g = uigridlayout(app.ZonesTab, [2 1], 'RowHeight', {22, '1x'});
            app.ZonesNote = uilabel(g, 'Text', '', 'FontColor', [0.37 0.42 0.48]);
            app.ZonesAxes = uiaxes(g);

            app.StepsTab = uitab(app.Tabs, 'Title', 'Every detected step');
            g = uigridlayout(app.StepsTab, [4 1], 'RowHeight', {22, '1x', 22, '1x'});
            % must start as graphics arrays: indexing a component into the default [] converts it to a double
            app.StepLabels = gobjects(1, 2); app.StepTables = gobjects(1, 2);
            for k = 1:2
                app.StepLabels(k) = uilabel(g, 'Text', '', 'FontWeight', 'bold');
                app.StepTables(k) = uitable(g, 'RowName', {});
            end

            app.CompareTab = uitab(app.Tabs, 'Title', 'Compare saved');
            g = uigridlayout(app.CompareTab, [3 1], 'RowHeight', {22, '1x', '1x'});
            app.CompareNote = uilabel(g, 'Text', 'Ctrl+click two or more saved results on the left, then press Compare selected.', 'FontColor', [0.37 0.42 0.48]);
            app.CompareTable = uitable(g, 'RowName', {});
            app.CompareAxes = uiaxes(g);
        end
    end

    % =================================================================== storage
    methods
        function loadStore(app)
            if isfile(app.StoreFile)
                try
                    s = load(app.StoreFile, 'records', 'settings');
                    if isfield(s, 'records'), app.Records = s.records; end
                    if isfield(s, 'settings'), app.Settings = s.settings; end
                catch err
                    warning('loadsol:store', 'Could not read %s: %s', app.StoreFile, err.message);
                end
            end
        end

        function ok = persist(app)
            ok = true;
            try
                folder = fileparts(app.StoreFile);
                if ~isfolder(folder), mkdir(folder); end
                records = app.Records; settings = app.Settings;
                save(app.StoreFile, 'records', 'settings', '-v7');
            catch err
                ok = false;
                app.alert(sprintf('Could not save to %s:\n%s', app.StoreFile, err.message), 'Save failed');
            end
            app.updateStorageLabel();
        end
    end

    % =================================================================== opening files
    methods
        function openFiles(app, paths)
            %OPENFILES  Analyze one or more .txt files and add them to "Opened files".
            paths = cellstr(paths);
            firstId = '';
            for i = 1:numel(paths)
                [~, nm, ext] = fileparts(paths{i});
                e = struct('id', LoadsolAnalyzer.newId(), 'fileName', [nm ext], 'path', paths{i}, 'text', '', 'result', [], 'err', '');
                try
                    e.text = fileread(paths{i});
                    e.result = loadsolAnalyze(paths{i}, app.Settings, e.text);
                catch err
                    e.err = err.message;
                end
                app.Opened(end+1) = e;
                if isempty(firstId), firstId = e.id; end
            end
            if ~isempty(firstId), app.Current = struct('kind', 'open', 'id', firstId); end
            app.refreshLists(); app.showCurrent();
        end
    end

    methods (Access = private)
        function openDialog(app)
            [f, p] = uigetfile({'*.txt', 'loadsol exports (*.txt)'}, 'Open loadsol .txt files', 'MultiSelect', 'on');
            figure(app.Figure);
            if isequal(f, 0), return; end
            app.openFiles(fullfile(p, cellstr(f)));
        end
    end

    % =================================================================== lists + selection
    methods (Access = private)
        function refreshLists(app)
            labels = arrayfun(@(o) LoadsolAnalyzer.openLabel(o), app.Opened, 'UniformOutput', false);
            app.OpenList.Items = labels; app.OpenList.ItemsData = {app.Opened.id};
            if strcmp(app.Current.kind, 'open') && any(strcmp({app.Opened.id}, app.Current.id))
                app.OpenList.Value = app.Current.id;
            elseif ~isempty(app.Opened)
                app.OpenList.Value = {};
            end
            app.refreshSaved(app.SearchField.Value);
            app.updateStorageLabel();
        end

        function refreshSaved(app, query)
            q = lower(strtrim(query));
            keep = true(1, numel(app.Records));
            for i = 1:numel(app.Records)
                r = app.Records{i};
                keep(i) = isempty(q) || contains(lower(strjoin({r.name, r.comment, r.fileName, r.recordedAt}, ' ')), q);
            end
            recs = app.Records(keep);
            items = cellfun(@(r) sprintf('%s   (%s · %s)', r.name, LoadsolAnalyzer.ifEmpty(r.recordedAt, r.savedAt), ...
                strjoin({r.feet.side}, '+')), recs, 'UniformOutput', false);
            ids = cellfun(@(r) r.id, recs, 'UniformOutput', false);
            prev = app.SavedList.Value; if ~iscell(prev), prev = {prev}; end
            app.SavedList.Items = items; app.SavedList.ItemsData = ids;
            if strcmp(app.Current.kind, 'saved') && any(strcmp(ids, app.Current.id))
                app.SavedList.Value = {app.Current.id};
            else
                app.SavedList.Value = prev(ismember(prev, ids));
            end
            app.updateButtons();
        end

        function onOpenSelect(app)
            app.Current = struct('kind', 'open', 'id', app.OpenList.Value);
            app.SavedList.Value = {}; app.updateButtons();
            app.showCurrent();
        end

        function onSavedSelect(app)
            v = app.SavedList.Value; app.updateButtons();
            if isempty(v), return; end
            if isscalar(v)
                app.Current = struct('kind', 'saved', 'id', v{1});
                app.OpenList.Value = {};
                app.showCurrent();
            end
        end

        function updateButtons(app)
            n = numel(app.SavedList.Value);
            app.CompareBtn.Enable = matlab.lang.OnOffSwitchState(n >= 2);
            app.CompareBtn.Text = sprintf('Compare selected%s', LoadsolAnalyzer.ifElse(n >= 2, sprintf(' (%d)', n), ''));
            app.DeleteBtn.Enable = matlab.lang.OnOffSwitchState(n >= 1);
        end

        function updateStorageLabel(app)
            kb = 0; if isfile(app.StoreFile), d = dir(app.StoreFile); kb = d.bytes / 1024; end
            app.StorageLabel.Text = sprintf('%d saved · %.0f KB\n%s', numel(app.Records), kb, app.StoreFile);
        end

        function openStoreFolder(app)
            folder = fileparts(app.StoreFile);
            if ~isfolder(folder), mkdir(folder); end
            if ispc, winopen(folder); else, app.alert(folder, 'Storage folder'); end
        end
    end

    % =================================================================== showing a result
    methods
        function showCurrent(app)
            switch app.Current.kind
                case 'open'
                    e = app.Opened(strcmp({app.Opened.id}, app.Current.id));
                    if isempty(e), app.showEmpty(); return; end
                    if ~isempty(e.err)
                        app.showEmpty(sprintf('<b>%s</b>: couldn''t read this file: %s', LoadsolAnalyzer.esc(e.fileName), LoadsolAnalyzer.esc(e.err)));
                        app.CloseBtn.Visible = 'on'; return;
                    end
                    app.showResult(e.result, 'open');
                case 'saved'
                    i = app.recordIndex(app.Current.id);
                    if isempty(i), app.showEmpty(); return; end
                    app.showResult(app.Records{i}, 'saved');
                otherwise
                    app.showEmpty();
            end
        end
    end

    methods (Access = private)
        function showEmpty(app, msg)
            if nargin < 2, msg = 'Click <b>Open .txt files</b> to load loadsol exports (one or both feet, several at once is fine).'; end
            app.CurrentResult = [];
            app.NameField.Value = ''; app.NameField.Enable = 'off';
            [app.SaveBtn.Visible, app.RenameBtn.Visible, app.CloseBtn.Visible] = deal('off');
            app.InfoLabel.Text = msg;
            app.SummaryTable.Data = {}; app.SummaryTable.ColumnName = {}; app.SummaryNote.Text = '';
            for ax = [app.TraceAxes app.PeaksAxes app.ZonesAxes], cla(ax); legend(ax, 'off'); title(ax, ''); end
            app.ZonesNote.Text = '';
            for k = 1:2, app.StepTables(k).Data = {}; app.StepLabels(k).Text = ''; end
        end

        function showResult(app, res, kind)
            app.CurrentResult = res;
            app.NameField.Enable = 'on';
            if strcmp(kind, 'saved')
                app.NameField.Value = res.name;
                app.SaveBtn.Visible = 'off'; app.RenameBtn.Visible = 'on'; app.CloseBtn.Visible = 'off';
            else
                app.NameField.Value = LoadsolAnalyzer.ifEmpty(res.comment, regexprep(res.fileName, '\.txt$', '', 'ignorecase'));
                app.SaveBtn.Visible = 'on'; app.RenameBtn.Visible = 'off'; app.CloseBtn.Visible = 'on';
            end
            app.InfoLabel.Text = app.infoHtml(res, kind);
            sides = {res.feet.side};   % grey out the Left/Right toggle for a foot this file doesn't have
            app.ShowLeftCheck.Enable = matlab.lang.OnOffSwitchState(any(strcmp(sides, 'L')));
            app.ShowRightCheck.Enable = matlab.lang.OnOffSwitchState(any(strcmp(sides, 'R')));
            app.drawSummary(); app.drawTrace(); app.drawPeaks(); app.drawZones(); app.drawSteps();
            if app.Tabs.SelectedTab == app.CompareTab, app.Tabs.SelectedTab = app.SummaryTab; end
        end

        function html = infoHtml(~, res, kind)
            E = @LoadsolAnalyzer.esc;
            parts = {sprintf('File <b>%s</b>', E(res.fileName))};
            if ~isempty(res.recordedAt), parts{end+1} = ['recorded ' E(res.recordedAt)]; end
            if ~isempty(res.comment), parts{end+1} = sprintf('comment &ldquo;%s&rdquo;', E(res.comment)); end
            feetTxt = arrayfun(@(f) sprintf('<span style="color:%s">%s (%s)</span>', ...
                LoadsolAnalyzer.hex(LoadsolAnalyzer.sideColor(f.side)), LoadsolAnalyzer.sideName(f.side), E(f.sensor)), res.feet, 'UniformOutput', false);
            parts{end+1} = strjoin(feetTxt, ', ');
            html = strjoin(parts, ' &middot; ');
            if strcmp(kind, 'saved'), html = ['Saved ' E(res.savedAt) '<br>' html]; end
            if ~isempty(res.notes)
                nt = arrayfun(@(n) sprintf('%s @ %.2f s', E(n.text), n.t), res.notes, 'UniformOutput', false);
                html = [html '<br>Notes in file: ' strjoin(nt, '; ')];
            end
            s = res.settings;
            html = [html sprintf(['<br><span style="color:#5f6b7a">Steps: total &gt; %g N, contact %g&ndash;%g s. Steps cut off at the ' ...
                'start/end of the recording are excluded.</span>'], s.thr, s.minContact, s.maxContact)];
        end

        % ---------------------------------------------------------- summary table
        function drawSummary(app)
            res = app.CurrentResult; feet = res.feet; hasSym = ~isempty(res.symmetry);
            rows = {
                'Steps used', 'steps', 0, ''
                'Median step peak force', 'medianPeak', 1, 'N'
                'Mean step peak force', 'meanPeak', 1, 'N'
                'SD of step peaks', 'sdPeak', 1, 'N'
                'Highest step peak', 'maxPeak', 1, 'N'
                'Median of step average force', 'medianStepAvg', 1, 'N'
                'Average total force (stance)', 'avgTotal', 1, 'N'
                'Average heel force', 'heel', 1, 'N'
                'Average midfoot force', 'mid', 1, 'N'
                'Average forefoot force', 'front', 1, 'N'
                'Median peak heel', 'medianPeakHeel', 1, 'N'
                'Median peak midfoot', 'medianPeakMid', 1, 'N'
                'Median peak forefoot', 'medianPeakFront', 1, 'N'
                'Median contact time', 'medianContact', 3, 's'
                'Median stride time', 'medianStride', 3, 's'
                'Median impulse', 'medianImpulse', 1, 'N·s'
                '#Whole recording (all samples above threshold)', '', 0, ''
                'Peak force', 'trialMax', 1, 'N'
                'Average total force', 'loadedAvg', 1, 'N'
                'Average heel force', 'loadedHeel', 1, 'N'
                'Average midfoot force', 'loadedMid', 1, 'N'
                'Average forefoot force', 'loadedFront', 1, 'N'
                'Time loaded', 'loadedTime', 2, 's'};
            nc = 1 + numel(feet) + hasSym;
            data = cell(size(rows, 1), nc); secRows = [];
            for i = 1:size(rows, 1)
                [label, key, d, unit] = rows{i, :};
                if startsWith(label, '#')
                    data(i, :) = {''}; data{i, 1} = label(2:end); secRows(end+1) = i; continue; %#ok<AGROW>
                end
                data{i, 1} = label;
                for k = 1:numel(feet), data{i, 1 + k} = LoadsolAnalyzer.fmt(feet(k).summary.(key), d, unit); end
                if hasSym
                    data{i, nc} = '';
                    if isfield(res.symmetry, key), data{i, nc} = LoadsolAnalyzer.fmtSI(res.symmetry.(key)); end
                end
            end
            cols = [{'Metric (complete steps)'}, arrayfun(@(f) LoadsolAnalyzer.sideName(f.side), feet, 'UniformOutput', false)];
            if hasSym, cols{end+1} = 'L–R symmetry'; end
            t = app.SummaryTable;
            removeStyle(t);
            t.Data = data; t.ColumnName = cols; t.ColumnWidth = [{260}, repmat({'auto'}, 1, nc - 1)];
            addStyle(t, uistyle('HorizontalAlignment', 'right'), 'column', 2:nc);
            for k = 1:numel(feet), addStyle(t, uistyle('FontColor', LoadsolAnalyzer.sideColor(feet(k).side)), 'column', 1 + k); end
            for r = secRows, addStyle(t, uistyle('FontWeight', 'bold', 'BackgroundColor', [0.94 0.95 0.96], 'FontColor', [0.37 0.42 0.48]), 'row', r); end
            app.SummaryNote.Text = LoadsolAnalyzer.ifElse(hasSym, 'Symmetry = (L − R) / mean(L, R). Positive means the left is higher.', '');
        end

        % ---------------------------------------------------------- force vs time
        function drawTrace(app)
            res = app.CurrentResult; ax = app.TraceAxes;
            cla(ax); if isempty(res), return; end
            % Left / Right checkboxes hide a foot; a foot with no L/R label is always shown
            show = arrayfun(@(f) ~(strcmp(f.side, 'L') && ~app.ShowLeftCheck.Value) && ~(strcmp(f.side, 'R') && ~app.ShowRightCheck.Value), res.feet);
            feet = res.feet(show);
            if isempty(feet)
                legend(ax, 'off'); title(ax, 'Both feet are hidden. Tick Left or Right above to show one.'); return;
            end
            hold(ax, 'on');
            yTop = max(arrayfun(@(f) max(f.trace.total), feet));   % scale to the visible side(s)
            zoneNames = {'heel', 'mid', 'front'};
            for k = 1:numel(feet)
                f = feet(k); col = LoadsolAnalyzer.sideColor(f.side); ls = LoadsolAnalyzer.ifElse(strcmp(f.side, 'R'), '--', '-');
                if app.ZonesCheck.Value
                    for z = 1:3
                        plot(ax, f.trace.t, f.trace.(zoneNames{z}), 'Color', app.ZoneColors(z, :), 'LineStyle', ls, 'LineWidth', 1, ...
                            'DisplayName', sprintf('%s %s', LoadsolAnalyzer.sideName(f.side), zoneNames{z}));
                    end
                end
                plot(ax, f.trace.t, f.trace.total, 'Color', col, 'LineWidth', 1.7, 'DisplayName', [LoadsolAnalyzer.sideName(f.side) ' total']);
                % steps used: a bar per step along the top, one row per foot
                ok = f.steps(strcmp({f.steps.status}, 'ok'));
                if ~isempty(ok)
                    x = [[ok.startTime]; [ok.endTime]; nan(1, numel(ok))];
                    y = repmat(yTop * (1.05 + 0.035 * (k - 1)), size(x));
                    plot(ax, x(:), y(:), 'Color', col, 'LineWidth', 4, 'DisplayName', [LoadsolAnalyzer.sideName(f.side) ' steps used']);
                end
            end
            hold(ax, 'off');
            xlim(ax, [0 max(arrayfun(@(f) f.trace.t(end), feet))]); ylim(ax, [0 yTop * 1.15]);
            xlabel(ax, 'Time (s)'); ylabel(ax, 'Force (N)'); grid(ax, 'on'); box(ax, 'off');
            if numel(feet) < numel(res.feet)
                title(ax, sprintf('Total force vs time (%s only)', strjoin(arrayfun(@(f) LoadsolAnalyzer.sideName(f.side), feet, 'UniformOutput', false), ' + ')));
            else
                title(ax, 'Total force vs time');
            end
            legend(ax, 'Location', 'northoutside', 'Orientation', 'horizontal', 'Box', 'off');
        end

        % ---------------------------------------------------------- step peaks
        function drawPeaks(app)
            res = app.CurrentResult; ax = app.PeaksAxes;
            cla(ax); legend(ax, 'off'); hold(ax, 'on');
            maxN = 0; yTop = 0;
            for f = res.feet(:)'
                ok = f.steps(strcmp({f.steps.status}, 'ok'));
                if isempty(ok), continue; end
                col = LoadsolAnalyzer.sideColor(f.side); n = numel(ok); maxN = max(maxN, n); yTop = max(yTop, max([ok.peak]));
                plot(ax, 1:n, [ok.peak], '-o', 'Color', col, 'MarkerFaceColor', col, 'MarkerSize', 7, 'LineWidth', 1, ...
                    'DisplayName', LoadsolAnalyzer.sideName(f.side));
                yline(ax, f.summary.medianPeak, '--', 'Color', col, 'LineWidth', 1.5, ...
                    'DisplayName', sprintf('%s median %.1f N', LoadsolAnalyzer.sideName(f.side), f.summary.medianPeak));
            end
            hold(ax, 'off');
            if maxN == 0
                title(ax, 'No complete steps found (normal for a standing or single-leg trial)'); return;
            end
            xlim(ax, [0.5 maxN + 0.5]); ylim(ax, [0 yTop * 1.15]); xticks(ax, 1:max(1, ceil(maxN / 25)):maxN);
            xlabel(ax, 'Complete step #'); ylabel(ax, 'Peak force (N)'); grid(ax, 'on'); box(ax, 'off');
            title(ax, 'Peak force per step (dashed = median)');
            legend(ax, 'Location', 'northoutside', 'Orientation', 'horizontal', 'Box', 'off');
        end

        % ---------------------------------------------------------- sections
        function drawZones(app)
            res = app.CurrentResult; ax = app.ZonesAxes; feet = res.feet;
            cla(ax); legend(ax, 'off');
            useSteps = any(arrayfun(@(f) f.summary.steps > 0, feet));
            if useSteps
                keys = {'heel', 'mid', 'front'}; pct = {'heelPct', 'midPct', 'frontPct'};
                app.ZonesNote.Text = 'Average force by section during stance (complete steps).';
            else
                keys = {'loadedHeel', 'loadedMid', 'loadedFront'}; pct = {};
                app.ZonesNote.Text = 'No complete steps, so these are whole-recording averages (all samples above the threshold).';
            end
            V = zeros(3, numel(feet)); P = V;
            for k = 1:numel(feet)
                s = feet(k).summary;
                for z = 1:3
                    V(z, k) = s.(keys{z});
                    if isempty(pct), P(z, k) = s.(keys{z}) / s.loadedAvg * 100; else, P(z, k) = s.(pct{z}); end
                end
            end
            Vp = V; Vp(~isfinite(Vp)) = 0;
            b = barh(ax, 1:3, Vp, 'grouped');
            for k = 1:numel(feet), b(k).FaceColor = LoadsolAnalyzer.sideColor(feet(k).side); b(k).DisplayName = LoadsolAnalyzer.sideName(feet(k).side); end
            hold(ax, 'on');
            for k = 1:numel(feet)
                for z = 1:3
                    text(ax, b(k).YEndPoints(z) + max(Vp(:)) * 0.01, b(k).XEndPoints(z), ...
                        sprintf('%s (%s%%)', LoadsolAnalyzer.fmt(V(z, k), 1, 'N'), LoadsolAnalyzer.fmt(P(z, k), 0, '')), ...
                        'VerticalAlignment', 'middle', 'FontSize', 10, 'Color', [0.3 0.3 0.3]);
                end
            end
            hold(ax, 'off');
            yticks(ax, 1:3); yticklabels(ax, {'Heel', 'Mid', 'Front'}); set(ax, 'YDir', 'reverse');
            xlim(ax, [0 max(1, max(Vp(:))) * 1.25]); xlabel(ax, 'Force (N)'); grid(ax, 'on'); box(ax, 'off');
            legend(ax, 'Location', 'northoutside', 'Orientation', 'horizontal', 'Box', 'off');
        end

        % ---------------------------------------------------------- every step
        function drawSteps(app)
            res = app.CurrentResult;
            cols = {'#', 'Status', 'Start (s)', 'End (s)', 'Contact (s)', 'Peak (N)', 'Peak at (s)', 'Avg (N)', ...
                'Heel avg (N)', 'Mid avg (N)', 'Front avg (N)', 'Peak heel (N)', 'Peak mid (N)', 'Peak front (N)', 'Impulse (N·s)'};
            label = containers.Map({'ok', 'partial', 'long', 'small'}, {'used', 'cut off', 'too long', 'too small'});
            for k = 1:2
                t = app.StepTables(k); removeStyle(t);
                if k > numel(res.feet), t.Data = {}; t.ColumnName = {}; app.StepLabels(k).Text = ''; t.Visible = 'off'; continue; end
                f = res.feet(k); st = f.steps; t.Visible = 'on';
                app.StepLabels(k).Text = sprintf('%s (%s): %d detected, %d used', LoadsolAnalyzer.sideName(f.side), f.sensor, numel(st), f.summary.steps);
                app.StepLabels(k).FontColor = LoadsolAnalyzer.sideColor(f.side);
                D = cell(numel(st), numel(cols));
                for i = 1:numel(st)
                    s = st(i); F = @LoadsolAnalyzer.fmt;
                    D(i, :) = {s.n, label(s.status), F(s.startTime, 2, ''), F(s.endTime, 2, ''), F(s.contact, 3, ''), F(s.peak, 1, ''), ...
                        F(s.peakTime, 2, ''), F(s.avg, 1, ''), F(s.heel, 1, ''), F(s.mid, 1, ''), F(s.front, 1, ''), ...
                        F(s.peakHeel, 1, ''), F(s.peakMid, 1, ''), F(s.peakFront, 1, ''), F(s.impulse, 1, '')};
                end
                t.Data = D; t.ColumnName = cols;
                addStyle(t, uistyle('HorizontalAlignment', 'right'), 'column', [1 3:numel(cols)]);
                used = find(strcmp({st.status}, 'ok')); other = setdiff(1:numel(st), used);
                if ~isempty(used), addStyle(t, uistyle('FontColor', app.Ok), 'cell', [used(:), 2 * ones(numel(used), 1)]); end
                if ~isempty(other), addStyle(t, uistyle('FontColor', app.Warn, 'FontAngle', 'italic'), 'row', other); end
            end
        end
    end

    % =================================================================== compare saved
    methods
        function showCompare(app, ids)
            if nargin < 2, ids = app.SavedList.Value; end
            if ~iscell(ids), ids = {ids}; end
            recs = cellfun(@(id) app.Records{app.recordIndex(id)}, ids, 'UniformOutput', false);
            if numel(recs) < 2, return; end
            two = numel(recs) == 2;
            if two && ~isempty(recs{1}.recordedAt) && ~isempty(recs{2}.recordedAt) && string(recs{2}.recordedAt) < string(recs{1}.recordedAt)
                recs = recs([2 1]);   % two results: earlier recording first, so it is the baseline
            end
            metrics = {'steps', 'Steps', 0; 'medianPeak', 'Median peak (N)', 1; 'maxPeak', 'Max peak (N)', 1; 'avgTotal', 'Avg total (N)', 1; ...
                'heel', 'Heel (N)', 1; 'mid', 'Mid (N)', 1; 'front', 'Front (N)', 1; 'medianContact', 'Contact (s)', 3};
            cols = {'Name', 'Recorded'};
            for m = 1:size(metrics, 1), cols = [cols, {[metrics{m, 2} ' L'], [metrics{m, 2} ' R']}]; end %#ok<AGROW>
            cols = [cols, {'Symmetry peak', 'Symmetry avg'}];
            D = cell(numel(recs) + two, numel(cols));
            V = nan(numel(recs), numel(cols) - 2);   % unrounded values behind each cell, for the % difference row
            for i = 1:numel(recs)
                r = recs{i}; row = {r.name, r.recordedAt};
                for m = 1:size(metrics, 1)
                    for side = 'LR'
                        f = r.feet(strcmp({r.feet.side}, side));
                        if isempty(f), row{end+1} = '–'; %#ok<AGROW>
                        else, row{end+1} = LoadsolAnalyzer.fmt(f.summary.(metrics{m, 1}), metrics{m, 3}, ''); V(i, numel(row) - 2) = f.summary.(metrics{m, 1}); end %#ok<AGROW>
                    end
                end
                sym = r.symmetry; if isempty(sym), sym = struct('medianPeak', NaN, 'avgTotal', NaN); end
                V(i, end - 1:end) = [sym.medianPeak, sym.avgTotal];
                D(i, :) = [row, {LoadsolAnalyzer.fmtSI(sym.medianPeak), LoadsolAnalyzer.fmtSI(sym.avgTotal)}];
            end
            if two   % % difference = (2nd − 1st) / |1st| × 100; symmetry is already a %, so its change is in percentage points
                pct = arrayfun(@(k) LoadsolAnalyzer.fmtPct(LoadsolAnalyzer.pctDiff(V(1, k), V(2, k)), '%'), 1:size(V, 2) - 2, 'UniformOutput', false);
                pp = arrayfun(@(k) LoadsolAnalyzer.fmtPct(V(2, k) - V(1, k), ' pp'), size(V, 2) - 1:size(V, 2), 'UniformOutput', false);
                D(3, :) = [{'% difference', '(row 2 − row 1) / row 1'}, pct, pp];
            end
            t = app.CompareTable; removeStyle(t);
            t.Data = D; t.ColumnName = cols;
            addStyle(t, uistyle('HorizontalAlignment', 'right'), 'column', 3:numel(cols));
            if two
                addStyle(t, uistyle('FontWeight', 'bold'), 'row', 3);
                app.CompareNote.Text = '% difference = (later − earlier) / earlier × 100, from unrounded values. Symmetry columns show the change in percentage points (pp).';
            else
                app.CompareNote.Text = sprintf('Comparing %d saved results. Select exactly two to add a %% difference row. Select a single result on the left to see its full view.', numel(recs));
            end

            ax = app.CompareAxes; cla(ax); legend(ax, 'off'); hold(ax, 'on');
            for side = 'LR'
                v = cellfun(@(r) LoadsolAnalyzer.footValue(r, side, 'medianPeak'), recs);
                if any(isfinite(v))
                    plot(ax, 1:numel(recs), v, '-o', 'Color', LoadsolAnalyzer.sideColor(side), 'MarkerFaceColor', LoadsolAnalyzer.sideColor(side), ...
                        'DisplayName', LoadsolAnalyzer.sideName(side));
                end
            end
            hold(ax, 'off');
            xlim(ax, [0.5 numel(recs) + 0.5]); xticks(ax, 1:numel(recs)); xticklabels(ax, cellfun(@(r) r.name, recs, 'UniformOutput', false));
            ylim(ax, [0 inf]); ylabel(ax, 'Median step peak (N)'); grid(ax, 'on'); box(ax, 'off'); title(ax, 'Median step peak per result');
            legend(ax, 'Location', 'northoutside', 'Orientation', 'horizontal', 'Box', 'off');
            app.Tabs.SelectedTab = app.CompareTab;
        end
    end

    % =================================================================== save / rename / close / delete
    methods
        function saveCurrent(app)
            if ~strcmp(app.Current.kind, 'open'), return; end
            i = find(strcmp({app.Opened.id}, app.Current.id), 1);
            rec = app.Opened(i).result;
            rec.id = LoadsolAnalyzer.newId();
            rec.name = LoadsolAnalyzer.ifEmpty(strtrim(app.NameField.Value), rec.fileName);
            rec.savedAt = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss'));
            app.Records = [{rec}, app.Records];
            if ~app.persist(), app.Records(1) = []; return; end
            app.Opened(i) = [];
            app.Current = struct('kind', 'saved', 'id', rec.id);
            app.refreshLists(); app.showCurrent();
            app.status(sprintf('Saved “%s”', rec.name));
        end

        function renameCurrent(app)
            i = app.recordIndex(app.Current.id); if isempty(i), return; end
            nm = strtrim(app.NameField.Value); if isempty(nm), return; end
            app.Records{i}.name = nm; app.persist(); app.refreshLists(); app.showCurrent();
            app.status(sprintf('Renamed to “%s”', nm));
        end

        function closeCurrent(app)
            if ~strcmp(app.Current.kind, 'open'), return; end
            app.Opened(strcmp({app.Opened.id}, app.Current.id)) = [];
            if isempty(app.Opened), app.Current = struct('kind', '', 'id', '');
            else, app.Current = struct('kind', 'open', 'id', app.Opened(1).id); end
            app.refreshLists(); app.showCurrent();
        end

        function deleteSelected(app, confirmFirst)
            if nargin < 2, confirmFirst = true; end
            ids = app.SavedList.Value; if ~iscell(ids), ids = {ids}; end
            if isempty(ids), return; end
            if confirmFirst
                names = cellfun(@(id) app.Records{app.recordIndex(id)}.name, ids, 'UniformOutput', false);
                msg = sprintf('Delete %d saved result(s)?\n\n%s', numel(ids), strjoin(names, newline));
                if ~strcmp(uiconfirm(app.Figure, msg, 'Delete', 'Options', {'Delete', 'Cancel'}, 'DefaultOption', 2, 'Icon', 'warning'), 'Delete'), return; end
            end
            keep = ~cellfun(@(r) any(strcmp(r.id, ids)), app.Records);
            app.Records = app.Records(keep); app.persist();
            if strcmp(app.Current.kind, 'saved') && any(strcmp(app.Current.id, ids)), app.Current = struct('kind', '', 'id', ''); end
            app.SavedList.Value = {}; app.refreshLists(); app.showCurrent();
            app.status(sprintf('Deleted %d result(s)', numel(ids)));
        end
    end

    % =================================================================== step settings
    methods
        function applySettings(app, s)
            app.Settings = s; app.persist();
            for i = 1:numel(app.Opened)
                if isempty(app.Opened(i).err)
                    app.Opened(i).result = loadsolAnalyze(app.Opened(i).path, s, app.Opened(i).text);
                end
            end
            app.showCurrent();
            app.status('Step settings applied to opened files (saved results keep the settings they were saved with)');
        end
    end

    methods (Access = private)
        function settingsDialog(app)
            d = uifigure('Name', 'Step detection', 'Position', [app.Figure.Position(1:2) + [420 300], 420 300], 'WindowStyle', 'modal', 'Resize', 'off');
            g = uigridlayout(d, [7 2], 'RowHeight', {50, 26, 26, 26, 26, '1x', 30}, 'ColumnWidth', {'1x', 110});
            l = uilabel(g, 'Text', ['A step is a stretch where total force stays above the threshold. Steps cut off at the ' ...
                'start/end, longer than the max, or with a peak under 30% of that foot''s median are not used. Opened files are ' ...
                're-analyzed; saved results keep their settings.'], 'WordWrap', 'on', 'FontColor', [0.37 0.42 0.48], 'FontSize', 11);
            l.Layout.Column = [1 2];
            spec = {'thr', 'Contact threshold (N)'; 'minContact', 'Min contact time (s)'; 'minGap', 'Merge gaps shorter than (s)'; 'maxContact', 'Max contact time (s)'};
            fld = struct();
            for i = 1:4
                uilabel(g, 'Text', spec{i, 2});
                fld.(spec{i, 1}) = uieditfield(g, 'numeric', 'Value', app.Settings.(spec{i, 1}), 'Limits', [0 Inf]);
            end
            uilabel(g, 'Text', '');
            uilabel(g, 'Text', '');
            bg = uigridlayout(g, [1 3], 'Padding', [0 0 0 0]); bg.Layout.Column = [1 2];
            uibutton(bg, 'Text', 'Defaults', 'ButtonPushedFcn', @(~, ~) resetDefaults());
            uibutton(bg, 'Text', 'Cancel', 'ButtonPushedFcn', @(~, ~) delete(d));
            uibutton(bg, 'Text', 'Apply', 'FontWeight', 'bold', 'ButtonPushedFcn', @(~, ~) apply());
            function resetDefaults()
                for k = 1:4, fld.(spec{k, 1}).Value = app.Defaults.(spec{k, 1}); end
            end
            function apply()
                s = app.Settings;
                for k = 1:4, s.(spec{k, 1}) = fld.(spec{k, 1}).Value; end
                delete(d); app.applySettings(s);
            end
        end

        function i = recordIndex(app, id)
            i = find(cellfun(@(r) strcmp(r.id, id), app.Records), 1);
        end

        function status(app, msg)
            app.StatusLabel.Text = msg;
        end

        function alert(app, msg, ttl)
            if strcmp(app.Figure.Visible, 'on'), uialert(app.Figure, msg, ttl); else, warning('loadsol:app', '%s', msg); end
        end
    end

    % =================================================================== helpers
    methods (Static)
        function s = fmt(v, d, unit)
            if isempty(v) || ~isfinite(v), s = '–'; return; end
            s = sprintf('%.*f', d, v);
            if ~isempty(unit), s = [s ' ' unit]; end
        end
        function s = fmtSI(v)
            if isempty(v) || ~isfinite(v), s = '–'; return; end
            s = sprintf('%s%.1f%%', LoadsolAnalyzer.ifElse(v > 0, '+', ''), v);
        end
        function d = pctDiff(a, b)   % % difference of b from baseline a
            if isfinite(a) && isfinite(b) && a ~= 0, d = (b - a) / abs(a) * 100; else, d = NaN; end
        end
        function s = fmtPct(v, unit)   % signed, 1 decimal; |v| < 0.05 shows as 0.0 (same as the web app)
            if isempty(v) || ~isfinite(v), s = '–'; return; end
            if abs(v) < 0.05, s = ['0.0' unit]; return; end
            s = sprintf('%s%.1f%s', LoadsolAnalyzer.ifElse(v > 0, '+', ''), v, unit);
        end
        function v = footValue(r, side, key)
            f = r.feet(strcmp({r.feet.side}, side));
            if isempty(f), v = NaN; else, v = f.summary.(key); end
        end
        function n = sideName(s)
            switch s, case 'L', n = 'Left'; case 'R', n = 'Right'; otherwise, n = 'Unknown side'; end
        end
        function c = sideColor(s)
            if strcmp(s, 'R'), c = LoadsolAnalyzer.ColorR; else, c = LoadsolAnalyzer.ColorL; end
        end
        function h = hex(c)
            h = sprintf('#%02x%02x%02x', round(c * 255));
        end
        function s = esc(s)
            s = strrep(strrep(strrep(char(s), '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
        end
        function v = ifEmpty(v, alt)
            if isempty(v), v = alt; end
        end
        function v = ifElse(c, a, b)
            if c, v = a; else, v = b; end
        end
        function id = newId()
            [~, id] = fileparts(tempname);
        end
        function s = openLabel(o)
            if ~isempty(o.err), s = ['⚠ ' o.fileName]; return; end
            s = LoadsolAnalyzer.ifEmpty(o.result.comment, regexprep(o.fileName, '\.txt$', '', 'ignorecase'));
        end
    end
end
