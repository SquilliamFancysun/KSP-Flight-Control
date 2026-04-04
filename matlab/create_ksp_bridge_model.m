function create_ksp_bridge_model()
% CREATE_KSP_BRIDGE_MODEL  Build a Simulink model pre-wired for the KSP UDP bridge.
%   Creates: UDP Receive (port 5556) -> MATLAB Function (unpack) -> Bus Selector
%            Constant/Inputs -> MATLAB Function (pack) -> UDP Send (port 5557)
%            Telemetry Dashboard subsystem with grouped scopes
%            Aerospace Blockset flight instruments (attitude, heading, climb rate)
%            Numeric displays for altitude, apoapsis, periapsis
%
%   Requires: Instrument Control Toolbox (for UDP blocks)
%             Aerospace Blockset (for flight instrument displays)

modelName = 'KSP_GNC_Bridge';

% Close if already open, create fresh
if bdIsLoaded(modelName), close_system(modelName, 0); end
new_system(modelName);
open_system(modelName);

% ── Solver settings: fixed-step 0.02 s (50 Hz) ──
set_param(modelName, ...
    'SolverType',       'Fixed-step', ...
    'FixedStep',        '0.02', ...
    'StopTime',         'inf', ...
    'Solver',           'FixedStepDiscrete');

% Load the Instrument Control Toolbox library
try
    load_system('instrumentlib');
catch
    error('create_ksp_bridge_model:noICT', ...
        ['Instrument Control Toolbox is not installed.\n', ...
         'Install it via the MATLAB Add-On Explorer, then re-run.']);
end

% ── UDP Receive block ──
udpRxPath = [modelName '/UDP_Receive_Telemetry'];
add_block('instrumentlib/UDP Receive', udpRxPath);
set_param(udpRxPath, 'Position', [50 100 200 160]);
set_param(udpRxPath, ...
    'LocalAddress',         '0.0.0.0', ...
    'LocalPort',            '5556', ...
    'DataSize',             '[240 1]', ...
    'DataType',             'uint8', ...
    'SampleTime',           '0.02', ...
    'EnableBlockingMode',   'off');

% ── Define Bus Object for telemetry struct ──
fields = { ...
    'timestamp',       1; ...
    'altitude',        1; ...
    'surface_speed',   1; ...
    'vertical_speed',  1; ...
    'heading',         1; ...
    'pitch',           1; ...
    'roll',            1; ...
    'quat_surface',    4; ...
    'omega_surface',   3; ...
    'apoapsis',        1; ...
    'periapsis',       1; ...
    'time_to_apo',     1; ...
    'orbital_speed',   1; ...
    'orbital_vspeed',  1; ...
    'orbital_heading', 1; ...
    'orbital_pitch',   1; ...
    'orbital_roll',    1; ...
    'quat_orbital',    4; ...
    'omega_orbital',   3  ...
};
nElems = size(fields, 1);
elems = Simulink.BusElement;
elems(nElems) = Simulink.BusElement;  % pre-allocate
for i = 1:nElems
    elems(i).Name       = fields{i,1};
    elems(i).Dimensions = fields{i,2};
    elems(i).DataType   = 'double';
end
telemBus = Simulink.Bus;
telemBus.Elements = elems;
assignin('base', 'KSP_TelemBus', telemBus);
fprintf('  Created Simulink.Bus object ''KSP_TelemBus'' in base workspace.\n');

% ── MATLAB Function: unpack telemetry ──
unpackPath = [modelName '/Unpack_Telemetry'];
add_block('simulink/User-Defined Functions/MATLAB Function', unpackPath);
set_param(unpackPath, 'Position', [280 90 450 170]);

% Set the MATLAB Function code via Stateflow API
rt = sfroot;
chart = rt.find('-isa', 'Stateflow.EMChart', 'Path', unpackPath);
chart.Script = sprintf([...
    'function telem = unpackTelemetry(raw)\n' ...
    '%%#codegen\n' ...
    '%% Unpack 240-byte UDP frame from KSP bridge into named struct.\n' ...
    '%% Header (bytes 1-8) is skipped; payload is 29 little-endian doubles.\n' ...
    '\n' ...
    'assert(isa(raw, ''uint8''));\n' ...
    'assert(numel(raw) == 240);\n' ...
    '\n' ...
    'd = typecast(raw(9:240), ''double'');  %% 29 doubles\n' ...
    '\n' ...
    'telem = struct( ...\n' ...
    '    ''timestamp'',       d(1),  ...\n' ...
    '    ''altitude'',        d(2),  ...\n' ...
    '    ''surface_speed'',   d(3),  ...\n' ...
    '    ''vertical_speed'',  d(4),  ...\n' ...
    '    ''heading'',         d(5),  ...\n' ...
    '    ''pitch'',           d(6),  ...\n' ...
    '    ''roll'',            d(7),  ...\n' ...
    '    ''quat_surface'',    d(8:11),  ...\n' ...
    '    ''omega_surface'',   d(12:14), ...\n' ...
    '    ''apoapsis'',        d(15), ...\n' ...
    '    ''periapsis'',       d(16), ...\n' ...
    '    ''time_to_apo'',     d(17), ...\n' ...
    '    ''orbital_speed'',   d(18), ...\n' ...
    '    ''orbital_vspeed'',  d(19), ...\n' ...
    '    ''orbital_heading'', d(20), ...\n' ...
    '    ''orbital_pitch'',   d(21), ...\n' ...
    '    ''orbital_roll'',    d(22), ...\n' ...
    '    ''quat_orbital'',    d(23:26), ...\n' ...
    '    ''omega_orbital'',   d(27:29)  ...\n' ...
    ');\n' ...
]);

% Configure output port to use the bus object
outData = chart.find('-isa', 'Stateflow.Data', 'Scope', 'Output', 'Name', 'telem');
outData.Props.Type.Method    = 'Bus Object';
outData.Props.Type.BusObject = 'KSP_TelemBus';

% ── MATLAB Function: pack command frame ──
packPath = [modelName '/Pack_Command'];
add_block('simulink/User-Defined Functions/MATLAB Function', packPath);
set_param(packPath, 'Position', [280 250 450 330]);

chartPack = rt.find('-isa', 'Stateflow.EMChart', 'Path', packPath);
chartPack.Script = sprintf([...
    'function frame = packCommand(throttle, pitch, yaw, roll)\n' ...
    '%%#codegen\n' ...
    '%% Pack a 40-byte UDP command frame for the KSP bridge.\n' ...
    '%% Header: magic 0x4D43, version 1, pad 0, seq 0\n' ...
    '\n' ...
    'header = uint8([hex2dec(''43''), hex2dec(''4D''), ...  %% 0x4D43 little-endian\n' ...
    '               uint8(1), uint8(0), ...                 %% version, pad\n' ...
    '               uint8(0), uint8(0), uint8(0), uint8(0)]); %% seq = 0\n' ...
    '\n' ...
    'body = typecast([double(throttle), double(pitch), ...\n' ...
    '                 double(yaw), double(roll)], ''uint8'');\n' ...
    '\n' ...
    'frame = uint8([header, body]);  %% 40 bytes\n' ...
]);

% ── UDP Send block ──
udpTxPath = [modelName '/UDP_Send_Commands'];
add_block('instrumentlib/UDP Send', udpTxPath);
set_param(udpTxPath, 'Position', [530 250 680 310]);
set_param(udpTxPath, ...
    'Host',       '127.0.0.1', ...
    'Port',       '5557');

% ── Input constants (throttle, pitch, yaw, roll) ──
% These are placeholders — replace with controller outputs
inputs = {'Throttle', 'Pitch_Cmd', 'Yaw_Cmd', 'Roll_Cmd'};
defaults = {'0', '0', '0', '0'};
yPos = [255, 275, 295, 315];
for i = 1:4
    cPath = [modelName '/' inputs{i}];
    add_block('simulink/Sources/Constant', cPath);
    set_param(cPath, 'Value', defaults{i});
    set_param(cPath, 'Position', [100 yPos(i)-10 160 yPos(i)+10]);
end

% ── Bus Selector (output from unpack) ──
busSelPath = [modelName '/Telemetry_Select'];
add_block('simulink/Signal Routing/Bus Selector', busSelPath);
set_param(busSelPath, 'Position', [530 60 580 310]);
% Pre-configure the bus selector to output the signals we need for the
% dashboard, scopes, nav ball, and numeric displays.
busSignals = strjoin({ ...
    'altitude', 'surface_speed', 'vertical_speed', ...
    'heading', 'pitch', 'roll', ...
    'omega_surface', ...
    'apoapsis', 'periapsis', 'time_to_apo', ...
    'orbital_speed'}, ',');
set_param(busSelPath, 'OutputSignals', busSignals);

% =====================================================================
%  TELEMETRY DASHBOARD — Scopes, Displays, and Nav Ball
% =====================================================================

% ── Flight Instruments (Aerospace Blockset) ──
% Load the Aerospace Blockset flight instruments library
try
    load_system('aerolibhmi');
    fprintf('  Loaded Aerospace Blockset flight instruments library.\n');
catch
    warning('create_ksp_bridge_model:noAero', ...
        ['Aerospace Blockset flight instruments library (aerolibhmi) not found.\n' ...
         'Install Aerospace Blockset via Add-On Explorer.\n' ...
         'Skipping flight instrument blocks.']);
end
hasAeroLib = bdIsLoaded('aerolibhmi');

if hasAeroLib
    % --- Attitude Indicator (Artificial Horizon) ---
    ahPath = [modelName '/Attitude_Indicator'];
    add_block('aerolibhmi/Artificial Horizon', ahPath);
    set_param(ahPath, 'Position', [820 40 920 130]);

    % Deg-to-Rad gain blocks (Aerospace instruments expect radians)
    pitchGainPath = [modelName '/Pitch_deg2rad'];
    add_block('simulink/Math Operations/Gain', pitchGainPath);
    set_param(pitchGainPath, 'Gain', 'pi/180');
    set_param(pitchGainPath, 'Position', [700 55 740 75]);

    rollGainPath = [modelName '/Roll_deg2rad'];
    add_block('simulink/Math Operations/Gain', rollGainPath);
    set_param(rollGainPath, 'Gain', 'pi/180');
    set_param(rollGainPath, 'Position', [700 95 740 115]);

    fprintf('  Added Attitude Indicator (Artificial Horizon).\n');

    % --- Heading Indicator ---
    hiMatch = find_system('aerolibhmi', 'SearchDepth', 2, ...
        'RegExp', 'on', 'Name', '(?i)heading');
    hasAeroHI = ~isempty(hiMatch);
    if hasAeroHI
        hiPath = [modelName '/Heading_Indicator'];
        add_block(hiMatch{1}, hiPath);
        set_param(hiPath, 'Position', [820 150 920 240]);
        fprintf('  Added Heading Indicator.\n');
    end

    % --- Climb Rate Indicator ---
    crMatch = find_system('aerolibhmi', 'SearchDepth', 2, ...
        'RegExp', 'on', 'Name', '(?i)climb');
    hasAeroCR = ~isempty(crMatch);
    if hasAeroCR
        crPath = [modelName '/ClimbRate_Indicator'];
        add_block(crMatch{1}, crPath);
        set_param(crPath, 'Position', [960 40 1060 130]);
        fprintf('  Added Climb Rate Indicator.\n');
    end
else
    hasAeroHI = false;
    hasAeroCR = false;
end
hasAeroAH = hasAeroLib;

% ── Numeric Display blocks ──
dispNames = {'Altitude_Display', 'Apoapsis_Display', 'Periapsis_Display'};
dispYPos  = [140, 175, 210];
for i = 1:3
    dPath = [modelName '/' dispNames{i}];
    add_block('simulink/Sinks/Display', dPath);
    set_param(dPath, 'Position', [700 dispYPos(i)-12 820 dispYPos(i)+12]);
end

% ── Telemetry Dashboard subsystem ──
dashPath = [modelName '/Telemetry_Dashboard'];
add_block('simulink/Ports & Subsystems/Subsystem', dashPath);
set_param(dashPath, 'Position', [700 240 870 460]);
% Remove the auto-generated In1/Out1 inside the subsystem
delete_line(dashPath, 'In1/1', 'Out1/1');
delete_block([dashPath '/Out1']);
delete_block([dashPath '/In1']);

% --- Subsystem inports ---
% Group 1: Altitude (altitude, vertical_speed)
% Group 2: Speed (surface_speed, orbital_speed)
% Group 3: Attitude (pitch, roll, heading)
% Group 4: Angular rates (omega_surface — 3-vector)
% Group 5: Orbital (apoapsis, periapsis, time_to_apo)
% Group 6: Commands (throttle, pitch_cmd, yaw_cmd, roll_cmd)
inportNames = { ...
    'altitude', 'vertical_speed', ...        % 1-2
    'surface_speed', 'orbital_speed', ...    % 3-4
    'pitch', 'roll', 'heading', ...          % 5-7
    'omega_surface', ...                     % 8
    'apoapsis', 'periapsis', 'time_to_apo', ... % 9-11
    'throttle', 'pitch_cmd', 'yaw_cmd', 'roll_cmd' ... % 12-15
};
nIn = numel(inportNames);
for i = 1:nIn
    ipPath = [dashPath '/' inportNames{i}];
    add_block('simulink/Sources/In1', ipPath);
    set_param(ipPath, 'Position', [30 40*i-10 60 40*i+10]);
    set_param(ipPath, 'Port', num2str(i));
end

% --- Scope: Altitude (altitude + vertical_speed) ---
scopeAltPath = [dashPath '/Altitude_Scope'];
add_block('simulink/Sinks/Scope', scopeAltPath);
set_param(scopeAltPath, 'Position', [250 20 310 60]);
set_param(scopeAltPath, 'NumInputPorts', '2');
set_param(scopeAltPath, 'LimitDataPoints', 'off');
add_line(dashPath, 'altitude/1',       'Altitude_Scope/1');
add_line(dashPath, 'vertical_speed/1', 'Altitude_Scope/2');

% --- Scope: Speed (surface_speed + orbital_speed) ---
scopeSpdPath = [dashPath '/Speed_Scope'];
add_block('simulink/Sinks/Scope', scopeSpdPath);
set_param(scopeSpdPath, 'Position', [250 90 310 130]);
set_param(scopeSpdPath, 'NumInputPorts', '2');
set_param(scopeSpdPath, 'LimitDataPoints', 'off');
add_line(dashPath, 'surface_speed/1', 'Speed_Scope/1');
add_line(dashPath, 'orbital_speed/1', 'Speed_Scope/2');

% --- Scope: Attitude (pitch + roll + heading) ---
scopeAttPath = [dashPath '/Attitude_Scope'];
add_block('simulink/Sinks/Scope', scopeAttPath);
set_param(scopeAttPath, 'Position', [250 160 310 200]);
set_param(scopeAttPath, 'NumInputPorts', '3');
set_param(scopeAttPath, 'LimitDataPoints', 'off');
add_line(dashPath, 'pitch/1',   'Attitude_Scope/1');
add_line(dashPath, 'roll/1',    'Attitude_Scope/2');
add_line(dashPath, 'heading/1', 'Attitude_Scope/3');

% --- Scope: Angular Rate (omega_surface 3-vector) ---
% Demux the 3-vector into separate scalar lines
demuxPath = [dashPath '/Demux_Omega'];
add_block('simulink/Signal Routing/Demux', demuxPath);
set_param(demuxPath, 'Outputs', '3');
set_param(demuxPath, 'Position', [140 290 145 340]);
add_line(dashPath, 'omega_surface/1', 'Demux_Omega/1');

scopeRatePath = [dashPath '/AngularRate_Scope'];
add_block('simulink/Sinks/Scope', scopeRatePath);
set_param(scopeRatePath, 'Position', [250 290 310 330]);
set_param(scopeRatePath, 'NumInputPorts', '3');
set_param(scopeRatePath, 'LimitDataPoints', 'off');
add_line(dashPath, 'Demux_Omega/1', 'AngularRate_Scope/1');
add_line(dashPath, 'Demux_Omega/2', 'AngularRate_Scope/2');
add_line(dashPath, 'Demux_Omega/3', 'AngularRate_Scope/3');

% --- Scope: Orbital (apoapsis + periapsis + time_to_apo) ---
scopeOrbPath = [dashPath '/Orbital_Scope'];
add_block('simulink/Sinks/Scope', scopeOrbPath);
set_param(scopeOrbPath, 'Position', [250 370 310 410]);
set_param(scopeOrbPath, 'NumInputPorts', '3');
set_param(scopeOrbPath, 'LimitDataPoints', 'off');
add_line(dashPath, 'apoapsis/1',    'Orbital_Scope/1');
add_line(dashPath, 'periapsis/1',   'Orbital_Scope/2');
add_line(dashPath, 'time_to_apo/1', 'Orbital_Scope/3');

% --- Scope: Commands (throttle + pitch + yaw + roll) ---
scopeCmdPath = [dashPath '/Commands_Scope'];
add_block('simulink/Sinks/Scope', scopeCmdPath);
set_param(scopeCmdPath, 'Position', [250 450 310 490]);
set_param(scopeCmdPath, 'NumInputPorts', '4');
set_param(scopeCmdPath, 'LimitDataPoints', 'off');
add_line(dashPath, 'throttle/1',  'Commands_Scope/1');
add_line(dashPath, 'pitch_cmd/1', 'Commands_Scope/2');
add_line(dashPath, 'yaw_cmd/1',   'Commands_Scope/3');
add_line(dashPath, 'roll_cmd/1',  'Commands_Scope/4');

% =====================================================================
%  WIRING — connect all blocks at the top level
% =====================================================================

% UDP Receive -> Unpack
add_line(modelName, 'UDP_Receive_Telemetry/1', 'Unpack_Telemetry/1');
% Unpack -> Bus Selector
add_line(modelName, 'Unpack_Telemetry/1', 'Telemetry_Select/1');
% Constants -> Pack
for i = 1:4
    add_line(modelName, [inputs{i} '/1'], ['Pack_Command/' num2str(i)]);
end
% Pack output -> Terminator (NOT connected to UDP Send by default)
% This prevents the model from overriding manual KSP controls.
% To enable command sending, delete the Terminator and connect
% Pack_Command/1 to UDP_Send_Commands/1.
termPath = [modelName '/Cmd_Terminator'];
add_block('simulink/Sinks/Terminator', termPath);
set_param(termPath, 'Position', [530 270 550 290]);
add_line(modelName, 'Pack_Command/1', 'Cmd_Terminator/1');

% Bus Selector output ports (order matches busSignals):
%  1=altitude, 2=surface_speed, 3=vertical_speed,
%  4=heading, 5=pitch, 6=roll,
%  7=omega_surface,
%  8=apoapsis, 9=periapsis, 10=time_to_apo,
%  11=orbital_speed

% Flight Instruments: placed but NOT auto-wired.
% Wire these manually in the model:
%   Telemetry_Select/5 -> Pitch_deg2rad -> Attitude_Indicator (pitch, rad)
%   Telemetry_Select/6 -> Roll_deg2rad  -> Attitude_Indicator (roll, rad)
%   Telemetry_Select/4 -> Heading_Indicator
%   Telemetry_Select/3 -> ClimbRate_Indicator (vertical_speed)
if hasAeroAH
    fprintf('  NOTE: Attitude Indicator placed but not wired. Connect Pitch_deg2rad and Roll_deg2rad manually.\n');
end
if hasAeroHI
    fprintf('  NOTE: Heading Indicator placed but not wired. Connect Telemetry_Select/4 manually.\n');
end
if hasAeroCR
    fprintf('  NOTE: Climb Rate Indicator placed but not wired. Connect Telemetry_Select/3 manually.\n');
end

% Numeric displays: altitude(1), apoapsis(8), periapsis(9)
add_line(modelName, 'Telemetry_Select/1', 'Altitude_Display/1');
add_line(modelName, 'Telemetry_Select/8', 'Apoapsis_Display/1');
add_line(modelName, 'Telemetry_Select/9', 'Periapsis_Display/1');

% Dashboard subsystem inputs (15 inports):
%  1=altitude, 2=vertical_speed, 3=surface_speed, 4=orbital_speed,
%  5=pitch, 6=roll, 7=heading, 8=omega_surface,
%  9=apoapsis, 10=periapsis, 11=time_to_apo,
%  12=throttle, 13=pitch_cmd, 14=yaw_cmd, 15=roll_cmd

% From bus selector -> dashboard
add_line(modelName, 'Telemetry_Select/1',  'Telemetry_Dashboard/1');   % altitude
add_line(modelName, 'Telemetry_Select/3',  'Telemetry_Dashboard/2');   % vertical_speed
add_line(modelName, 'Telemetry_Select/2',  'Telemetry_Dashboard/3');   % surface_speed
add_line(modelName, 'Telemetry_Select/11', 'Telemetry_Dashboard/4');   % orbital_speed
add_line(modelName, 'Telemetry_Select/5',  'Telemetry_Dashboard/5');   % pitch
add_line(modelName, 'Telemetry_Select/6',  'Telemetry_Dashboard/6');   % roll
add_line(modelName, 'Telemetry_Select/4',  'Telemetry_Dashboard/7');   % heading
add_line(modelName, 'Telemetry_Select/7',  'Telemetry_Dashboard/8');   % omega_surface
add_line(modelName, 'Telemetry_Select/8',  'Telemetry_Dashboard/9');   % apoapsis
add_line(modelName, 'Telemetry_Select/9',  'Telemetry_Dashboard/10');  % periapsis
add_line(modelName, 'Telemetry_Select/10', 'Telemetry_Dashboard/11');  % time_to_apo

% From command constants -> dashboard (so we can scope commanded values)
add_line(modelName, 'Throttle/1',  'Telemetry_Dashboard/12');
add_line(modelName, 'Pitch_Cmd/1', 'Telemetry_Dashboard/13');
add_line(modelName, 'Yaw_Cmd/1',   'Telemetry_Dashboard/14');
add_line(modelName, 'Roll_Cmd/1',  'Telemetry_Dashboard/15');

% ── Save ──
save_system(modelName);
fprintf('\n');
fprintf('Model "%s.slx" created and saved.\n', modelName);
fprintf('  UDP Receive: port 5556, 240 bytes uint8, Ts = 0.02 s\n');
fprintf('  UDP Send:    port 5557, 40 bytes uint8, to 127.0.0.1\n');
fprintf('  Solver:      Fixed-step discrete, 0.02 s (50 Hz)\n');
fprintf('\n');
fprintf('  Telemetry Dashboard:\n');
fprintf('    - Attitude Indicator:  Aerospace Blockset artificial horizon (pitch/roll)\n');
fprintf('    - Heading Indicator:   Aerospace Blockset compass (heading)\n');
fprintf('    - Climb Rate Indicator: Aerospace Blockset vertical speed\n');
fprintf('    - Altitude_Display:    Numeric altitude readout (m)\n');
fprintf('    - Apoapsis_Display:    Numeric apoapsis readout (m)\n');
fprintf('    - Periapsis_Display:   Numeric periapsis readout (m)\n');
fprintf('    - Telemetry_Dashboard subsystem contains:\n');
fprintf('        Altitude_Scope:    altitude + vertical_speed\n');
fprintf('        Speed_Scope:       surface_speed + orbital_speed\n');
fprintf('        Attitude_Scope:    pitch + roll + heading\n');
fprintf('        AngularRate_Scope: omega_surface (x, y, z)\n');
fprintf('        Orbital_Scope:     apoapsis + periapsis + time_to_apo\n');
fprintf('        Commands_Scope:    throttle + pitch/yaw/roll commands\n');
fprintf('\n');
fprintf('  Next steps:\n');
fprintf('    1. Press Ctrl+D to compile the model.\n');
fprintf('    2. Start krpc_bridge_server.py, then run the model.\n');
fprintf('    3. Open scopes inside Telemetry_Dashboard to view live plots.\n');
fprintf('    4. Flight instruments open automatically on simulation start.\n');
fprintf('    5. Replace Constant blocks with your controller outputs.\n');
fprintf('    6. To enable command sending: delete Cmd_Terminator and wire\n');
fprintf('       Pack_Command/1 -> UDP_Send_Commands/1.\n');
fprintf('       (Commands are disabled by default to avoid overriding manual KSP controls.)\n');

end
