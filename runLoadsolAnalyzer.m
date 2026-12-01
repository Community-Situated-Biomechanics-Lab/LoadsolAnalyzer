function runLoadsolAnalyzer()
%RUNLOADSOLANALYZER  Entry point for the standalone LoadsolAnalyzer.exe (also works in MATLAB).
%   A compiled app exits when this function returns, so wait until the window is closed.
app = LoadsolAnalyzer();
if isdeployed
    waitfor(app.Figure);
end
end
