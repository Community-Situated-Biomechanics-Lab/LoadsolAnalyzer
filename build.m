function build()
%BUILD  Compile LoadsolAnalyzer.exe with MATLAB Compiler (output: .\standalone).
here = fileparts(mfilename('fullpath'));
out = fullfile(here, 'standalone');
opts = compiler.build.StandaloneApplicationOptions(fullfile(here, 'runLoadsolAnalyzer.m'), ...
    'ExecutableName', 'LoadsolAnalyzer', 'OutputDir', out, ...
    'AdditionalFiles', {fullfile(here, 'LoadsolAnalyzer.m'), fullfile(here, 'loadsolAnalyze.m')}, ...
    'TreatInputsAsNumeric', 'off', 'Verbose', 'off');
r = compiler.build.standaloneWindowsApplication(opts);
fprintf('Built %s\n', strjoin(string(r.Files), ', '));
end
