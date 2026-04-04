% Example: Simple altitude controller
% This script implements a basic PID controller to maintain altitude

clear all; close all; clc;

%% Configuration
TARGET_ALTITUDE = 1000; % meters (hover altitude)
CONTROL_FREQUENCY = 10; % Hz
DURATION = 60; % seconds

% PID gains (these will need tuning for your specific vehicle)
Kp = 0.01;  % Proportional gain
Ki = 0.001; % Integral gain
Kd = 0.02;  % Derivative gain

%% Connect to KSP Bridge
fprintf('Connecting to KSP Bridge...\n');
bridge = KSPBridge('localhost', 5555);
bridge.connect();

info = bridge.getVesselInfo();
fprintf('Controlling vessel: %s\n', info.name);
fprintf('Target altitude: %.2f m\n', TARGET_ALTITUDE);

%% Initialize controller
dt = 1/CONTROL_FREQUENCY;
integral = 0;
lastError = 0;
startTime = tic;

% Data logging
maxSamples = DURATION * CONTROL_FREQUENCY;
logTime = zeros(maxSamples, 1);
logAltitude = zeros(maxSamples, 1);
logThrottle = zeros(maxSamples, 1);
logError = zeros(maxSamples, 1);
sampleCount = 0;

% Enable SAS for stability
bridge.setSAS(true);

fprintf('\nStarting altitude control...\n');
fprintf('Press Ctrl+C to stop\n\n');

%% Control loop
try
    while toc(startTime) < DURATION
        loopStart = tic;
        
        % Get current telemetry
        telemetry = bridge.getTelemetry();
        currentAltitude = telemetry.altitude;
        
        % Calculate error
        error = TARGET_ALTITUDE - currentAltitude;
        
        % PID controller
        integral = integral + error * dt;
        derivative = (error - lastError) / dt;
        
        % Anti-windup for integral term
        integral = max(min(integral, 100), -100);
        
        % Calculate control output (throttle)
        throttle = Kp * error + Ki * integral + Kd * derivative;
        
        % Saturate throttle to [0, 1]
        throttle = max(min(throttle, 1.0), 0.0);
        
        % Apply control
        bridge.setThrottle(throttle);
        
        % Log data
        sampleCount = sampleCount + 1;
        if sampleCount <= maxSamples
            logTime(sampleCount) = toc(startTime);
            logAltitude(sampleCount) = currentAltitude;
            logThrottle(sampleCount) = throttle;
            logError(sampleCount) = error;
        end
        
        % Display status
        fprintf('t=%.1fs | Alt: %7.2f m | Error: %7.2f m | Throttle: %.3f\n', ...
            toc(startTime), currentAltitude, error, throttle);
        
        % Update for next iteration
        lastError = error;
        
        % Wait for next control cycle
        elapsedTime = toc(loopStart);
        if elapsedTime < dt
            pause(dt - elapsedTime);
        end
    end
catch ME
    fprintf('\nControl loop interrupted: %s\n', ME.message);
end

%% Shutdown
fprintf('\nShutting down controller...\n');
bridge.setThrottle(0);
bridge.disconnect();

%% Trim and plot results
logTime = logTime(1:sampleCount);
logAltitude = logAltitude(1:sampleCount);
logThrottle = logThrottle(1:sampleCount);
logError = logError(1:sampleCount);

figure('Name', 'Altitude Controller Performance', 'Position', [100, 100, 1200, 800]);

subplot(3,1,1);
plot(logTime, logAltitude, 'b-', 'LineWidth', 1.5);
hold on;
yline(TARGET_ALTITUDE, 'r--', 'LineWidth', 2);
xlabel('Time (s)');
ylabel('Altitude (m)');
title('Altitude Response');
legend('Actual', 'Target');
grid on;

subplot(3,1,2);
plot(logTime, logError, 'r-', 'LineWidth', 1.5);
hold on;
yline(0, 'k--');
xlabel('Time (s)');
ylabel('Error (m)');
title('Altitude Error');
grid on;

subplot(3,1,3);
plot(logTime, logThrottle, 'g-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Throttle');
title('Control Input');
ylim([0, 1.1]);
grid on;

% Calculate performance metrics
settling_indices = find(abs(logError) < TARGET_ALTITUDE * 0.02); % 2% settling
if ~isempty(settling_indices)
    settling_time = logTime(settling_indices(1));
    fprintf('\nPerformance Metrics:\n');
    fprintf('  Settling time (2%%): %.2f s\n', settling_time);
end

mean_error = mean(abs(logError));
max_error = max(abs(logError));
fprintf('  Mean absolute error: %.2f m\n', mean_error);
fprintf('  Maximum error: %.2f m\n', max_error);

fprintf('\nControl complete!\n');
