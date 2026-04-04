%% KSP LKO Launch Controller for "spacecraft name"
% This script controls the specific KSP spacecraft "spacecraft name" from
% liftoff to a target low kerbin orbit

clear all; close all; clc;

%% Configuration

% Targets
TARGET_APOAPSIS = 100E3;    % target apoapsis for orbit
TARGET_PERIAPSIS = 100E3;   % target periapsis for orbit

% Controller 
CONTROL_FREQUENCY = 10;     % (Hz) control/sampling frequency
dt = 1/CONTROL_FREQUENCY;   % (s) sample time
duration = 5*60;            % (s) maximum duration 

%% Connect to KSP Bridge
fprintf('Connecting to KSP Bridge...\n');
bridge = KSPBridge('localhost', 5555);
bridge.connect();

%% Get vessel information
info = bridge.getVesselInfo();
fprintf('\nVessel Information:\n');
fprintf('  Name: %s\n', info.name);
fprintf('  Type: %s\n', info.type);
fprintf('  Situation: %s\n', info.situation);
fprintf('  Mass: %.2f kg\n', info.mass);
fprintf('  Body: %s\n', info.body);
max_gimbal = 5;

%% Initialize Controller

controller = AttitudeController();
Kp = 0.8;           % proportional gain
Kd = 0.4;           % derivative gain
kick_speed = 100;   % (m/s) surface speed
%% Data logging

%% Run Controller

% prelaunch sequence

% enable SAS
bridge.setSAS(false)   % Set SAS (only for testing)
% set throttle
bridge.setThrottle(1) %set throttle to 100%

% launch countdown
for i = 3:-1:1
    fprintf('%d...\n', i);
    pause(1);
end
fprintf('Liftoff! 🚀\n');

% liftoff sequence
bridge.activateStage;   % actvate stage zero
startTime = tic;          % start timer
state = 'liftoff';     % set state to liftoff for state machine

% Control loop
while toc(startTime) < duration

    loopStart = tic;  % time this iteration

    % Read telemetry
    telemetry = bridge.getTelemetry;    % get telemetry from vehicle
    t= toc(startTime);

    % State machine
    switch state
        case 'test'
            bridge.setPitchYawRoll(1,0,0)
        case 'liftoff'
            % 2-axis PD correction toward vertical
            [pitch_cmd, yaw_cmd] = controller.vertical_hold(...
                telemetry.pitch, telemetry.roll, t, Kp, Kd);

            % Normalize to gimbal range and clamp to [-1, 1]
            pitch_control = max(-1, min(1, pitch_cmd / max_gimbal));
            yaw_control   = max(-1, min(1, yaw_cmd / max_gimbal));

            % Send commands (both axes)
            bridge.setPitchYawRoll(pitch_control, yaw_control, 0);

            % Debug telemetry (~1 Hz)
            if mod(round(t * CONTROL_FREQUENCY), CONTROL_FREQUENCY) == 0
                fprintf('[%5.1fs] pitch=%5.1f  roll=%6.1f  err=%5.1f  cmd=[P:%+.2f Y:%+.2f]\n', ...
                    t, telemetry.pitch, telemetry.roll, 90-telemetry.pitch, ...
                    pitch_control, yaw_control);
            end
            
        case 'pitch_kick'
            %pitch kick
    end

    % Wait remaining sample time (subtract loop computation time)
    elapsed = toc(loopStart);
    pause(max(0, dt - elapsed));
end



%% Disconnect
bridge.disconnect();
fprintf('\nExample complete!\n');





