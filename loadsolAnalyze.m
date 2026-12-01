function res = loadsolAnalyze(file, opts, txt)
%LOADSOLANALYZE  Analyze one loadsol / loadapp .txt export.
%   res = loadsolAnalyze(file)            default step rules
%   res = loadsolAnalyze(file, opts)      opts fields (any subset): thr (N), minContact (s),
%                                         minGap (s), maxContact (s)
%   res = loadsolAnalyze(file, opts, txt) analyze text already in memory (file only names it)
%
%   Same parser, step rules and metrics as the Loadsol Analyzer web app, so the numbers match.
%     res.feet(k).summary   per-foot metrics (median/mean/SD/max step peak, section forces, ...)
%     res.feet(k).steps     every detected step, with status ok / partial / long / small
%     res.feet(k).trace     full-resolution t, total, heel, mid, front
%     res.symmetry          L-R symmetry in percent, or [] for a one-foot file
%
%   Step rules: total force > thr for minContact..maxContact seconds, gaps shorter than minGap
%   merged. Steps cut off at the start/end ("partial"), longer than maxContact ("long"), or with a
%   peak under 30% of that foot's median step peak ("small") are not used in the summary.

if nargin < 2 || isempty(opts), opts = struct(); end
opts = loadsolDefaults(opts);
file = string(file);
if nargin < 3, txt = fileread(file); end
[~, nm, ext] = fileparts(file);
fileName = char(nm + ext);

p = parseLoadsol(string(txt), fileName);
feet = struct('sensor', {}, 'side', {}, 'summary', {}, 'steps', {}, 'trace', {});
for k = 1:numel(p.feet)
    f = p.feet(k);
    steps = flagSmallSteps(detectSteps(f, opts));
    feet(k) = struct('sensor', f.sensor, 'side', f.side, 'summary', summarizeFoot(f, steps, opts.thr), ...
        'steps', rmfield(steps, {'a', 'b'}), ...
        'trace', struct('t', f.t, 'total', f.total, 'heel', f.heel, 'mid', f.mid, 'front', f.front));
end

L = find(strcmp({feet.side}, 'L'), 1); R = find(strcmp({feet.side}, 'R'), 1);
symmetry = [];
if ~isempty(L) && ~isempty(R)
    sL = feet(L).summary; sR = feet(R).summary;
    symmetry = struct('medianPeak', si(sL.medianPeak, sR.medianPeak), ...
        'avgTotal', si(sL.avgTotal, sR.avgTotal), 'medianContact', si(sL.medianContact, sR.medianContact));
end
res = struct('fileName', fileName, 'comment', p.comment, 'recordedAt', p.recordedAt, ...
    'notes', p.notes, 'settings', opts, 'feet', feet, 'symmetry', symmetry);
end

% ------------------------------------------------------------------ defaults
function o = loadsolDefaults(o)
d = struct('thr', 20, 'minContact', 0.15, 'minGap', 0.05, 'maxContact', 2.0);
for f = fieldnames(d)'
    if ~isfield(o, f{1}) || isempty(o.(f{1})), o.(f{1}) = d.(f{1}); end
end
o = orderfields(o, d);
end

% ------------------------------------------------------------------ parsing
function p = parseLoadsol(txt, fileName)
lines = splitlines(txt);
hIdx = find(contains(lines, "::"), 1);
if isempty(hIdx)
    error('loadsol:format', 'No sensor columns found (expected headers like PRX261-L::heel).');
end
ci = find(startsWith(lines, "Comment"), 1);
comment = '';
if ~isempty(ci), comment = char(strtrim(regexprep(lines(ci), '^Comment\s?', ''))); end

% Each insole is a group: SENSOR::heel / ::mid / ::front plus SENSOR (the total). Columns are
% mapped by name because the zone order differs between left and right insoles.
hdr = strtrim(split(lines(hIdx), char(9)));
names = strings(0, 1);
G = struct('heel', {}, 'mid', {}, 'front', {}, 'cols', {}, 'totalCol', {});
for i = 1:numel(hdr)
    tok = regexp(char(hdr(i)), '^(.+?)::(\w+)$', 'tokens', 'once');
    if isempty(tok), continue; end
    k = find(names == tok{1}, 1);
    if isempty(k)
        names(end+1, 1) = tok{1}; k = numel(names); %#ok<AGROW>
        G(k) = struct('heel', 0, 'mid', 0, 'front', 0, 'cols', [], 'totalCol', 0);
    end
    z = lower(tok{2});
    if any(strcmp(z, {'heel', 'mid', 'front'})), G(k).(z) = i; end
    G(k).cols(end+1) = i;
end
for i = 1:numel(hdr)
    k = find(names == hdr(i), 1);
    if ~isempty(k), G(k).totalCol = i; G(k).cols(end+1) = i; end
end
if isempty(names), error('loadsol:format', 'No numeric data rows found.'); end

sides = strings(numel(names), 1);
for k = 1:numel(names)
    tk = regexp(char(names(k)), '-([LR])$', 'tokens', 'once', 'ignorecase');
    if isempty(tk), sides(k) = "?"; else, sides(k) = upper(tk{1}); end
end
[~, order] = sort(sides);                       % stable: L before R
timeCol = arrayfun(@(g) min(g.cols) - 1, G);    % each group is preceded by its own time column
lastCol = max([G.cols]);

nl = numel(lines); F = numel(names);
T = nan(nl, F); H = T; M = T; FR = T; TOT = T; cnt = zeros(1, F);
notes = struct('t', {}, 'text', {});
for i = hIdx + 2:nl
    c = split(lines(i), char(9));
    if numel(c) < 3, continue; end
    v = str2double(c);
    for k = 1:F
        g = G(k);
        t = at(v, timeCol(k)); h = at(v, g.heel); m = at(v, g.mid); fr = at(v, g.front);
        tot = NaN; if g.totalCol > 0, tot = at(v, g.totalCol); end
        if ~isfinite(tot)
            if all(isfinite([h m fr])), tot = h + m + fr; else, tot = NaN; end
        end
        if ~isfinite(t) || ~isfinite(tot), continue; end   % this insole stopped recording
        cnt(k) = cnt(k) + 1; n = cnt(k);
        T(n, k) = t; H(n, k) = nz(h); M(n, k) = nz(m); FR(n, k) = nz(fr); TOT(n, k) = tot;
    end
    for j = lastCol + 1:numel(c)
        s = strtrim(c(j));
        if s ~= "" && ~isfinite(str2double(s))
            notes(end+1) = struct('t', at(v, 1), 'text', char(s)); %#ok<AGROW>
        end
    end
end

feet = struct('sensor', {}, 'side', {}, 't', {}, 'heel', {}, 'mid', {}, 'front', {}, 'total', {});
for k = order'
    n = cnt(k);
    if n == 0, continue; end
    feet(end+1) = struct('sensor', char(names(k)), 'side', char(sides(k)), 't', T(1:n, k), ... %#ok<AGROW>
        'heel', H(1:n, k), 'mid', M(1:n, k), 'front', FR(1:n, k), 'total', TOT(1:n, k));
end
if isempty(feet), error('loadsol:format', 'No numeric data rows found.'); end

tk = regexp(fileName, '(\d{4}-\d{2}-\d{2})_(\d{2})-(\d{2})-(\d{2})', 'tokens', 'once');
recordedAt = '';
if ~isempty(tk), recordedAt = sprintf('%s %s:%s:%s', tk{:}); end
p = struct('comment', comment, 'recordedAt', recordedAt, 'notes', notes, 'feet', feet);
end

function x = at(v, k)
if k < 1 || k > numel(v), x = NaN; else, x = v(k); end
end

function x = nz(x)
if isnan(x), x = 0; end
end

% ------------------------------------------------------------------ steps
function steps = detectSteps(f, o)
n = numel(f.t);
dt = median(diff(f.t(1:min(200, n))));
if isempty(dt) || ~isfinite(dt) || dt == 0, dt = 0.01; end

on = f.total(:).' > o.thr;
d = diff([false on false]);
s = find(d == 1); e = find(d == -1) - 1;
runs = zeros(0, 2);
for r = 1:numel(s)
    if ~isempty(runs) && f.t(s(r)) - f.t(runs(end, 2)) - dt < o.minGap
        runs(end, 2) = e(r);                          % merge a short dip into the step
    else
        runs(end+1, :) = [s(r) e(r)]; %#ok<AGROW>
    end
end

steps = struct('n', {}, 'status', {}, 'startTime', {}, 'endTime', {}, 'contact', {}, 'peak', {}, ...
    'peakTime', {}, 'avg', {}, 'heel', {}, 'mid', {}, 'front', {}, 'peakHeel', {}, 'peakMid', {}, ...
    'peakFront', {}, 'impulse', {}, 'a', {}, 'b', {});
k = 0;
for r = 1:size(runs, 1)
    a = runs(r, 1); b = runs(r, 2);
    contact = f.t(b) - f.t(a) + dt;
    if contact < o.minContact, continue; end
    k = k + 1;
    seg = a:b;
    [pk, ip] = max(f.total(seg));
    if a == 1 || b == n, status = 'partial';
    elseif contact > o.maxContact, status = 'long';
    else, status = 'ok';
    end
    steps(k, 1) = struct('n', k, 'status', status, 'startTime', f.t(a), 'endTime', f.t(b), ...
        'contact', contact, 'peak', pk, 'peakTime', f.t(a + ip - 1), 'avg', mean0(f.total(seg)), ...
        'heel', mean0(f.heel(seg)), 'mid', mean0(f.mid(seg)), 'front', mean0(f.front(seg)), ...
        'peakHeel', max(f.heel(seg)), 'peakMid', max(f.mid(seg)), 'peakFront', max(f.front(seg)), ...
        'impulse', sum(f.total(seg)) * dt, 'a', a, 'b', b);
end
end

function steps = flagSmallSteps(steps)
% A "step" far smaller than the foot's typical step is a shuffle or toe tap, not a step.
ok = find(strcmp({steps.status}, 'ok'));
med = median0([steps(ok).peak]);
for i = ok
    if steps(i).peak < 0.3 * med, steps(i).status = 'small'; end
end
end

% ------------------------------------------------------------------ per-foot summary
function S = summarizeFoot(f, steps, thr)
ok = steps(strcmp({steps.status}, 'ok'));
okIdx = [];
for s = ok(:)', okIdx = [okIdx, s.a:s.b]; end %#ok<AGROW>
peaks = [ok.peak];
started = steps([steps.a] > 1);                 % steps that start inside the recording
starts = [started.startTime];

S.steps = numel(ok);
S.stepsDetected = numel(steps);
S.medianPeak = median0(peaks);
S.meanPeak = mean0(peaks);
S.sdPeak = sd0(peaks);
S.maxPeak = max0(peaks);
S.medianStepAvg = median0([ok.avg]);
S.avgTotal = mean0(f.total(okIdx));
S.heel = mean0(f.heel(okIdx));
S.mid = mean0(f.mid(okIdx));
S.front = mean0(f.front(okIdx));
S.heelPct = S.heel / S.avgTotal * 100;
S.midPct = S.mid / S.avgTotal * 100;
S.frontPct = S.front / S.avgTotal * 100;
S.medianPeakHeel = median0([ok.peakHeel]);
S.medianPeakMid = median0([ok.peakMid]);
S.medianPeakFront = median0([ok.peakFront]);
S.medianContact = median0([ok.contact]);
S.medianStride = median0(diff(starts));
S.medianImpulse = median0([ok.impulse]);

% whole recording: every sample above the threshold (for standing / single-leg trials)
n = numel(f.t);
idx = find(f.total > thr);
dt = 0; if n > 1, dt = (f.t(end) - f.t(1)) / (n - 1); end
S.trialMax = max(f.total);
S.duration = f.t(end) - f.t(1);
S.loadedTime = numel(idx) * dt;
S.loadedAvg = mean0(f.total(idx));
S.loadedHeel = mean0(f.heel(idx));
S.loadedMid = mean0(f.mid(idx));
S.loadedFront = mean0(f.front(idx));
end

% ------------------------------------------------------------------ stats (NaN when undefined)
function m = mean0(x)
if isempty(x), m = NaN; else, m = sum(x) / numel(x); end
end
function m = median0(x)
if isempty(x), m = NaN; else, m = median(x); end
end
function m = max0(x)
if isempty(x), m = NaN; else, m = max(x); end
end
function s = sd0(x)
if numel(x) < 2, s = NaN; else, m = mean0(x); s = sqrt(sum((x - m).^2) / (numel(x) - 1)); end
end
function v = si(l, r)
if isfinite(l) && isfinite(r) && (l + r) ~= 0, v = (l - r) / ((l + r) / 2) * 100; else, v = NaN; end
end
