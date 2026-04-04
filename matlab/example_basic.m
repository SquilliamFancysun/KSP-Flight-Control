% Example: Basic connection and telemetry reading
% This script demonstrates how to connect to KSP and read telemetry

clear all; close all; clc;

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

%% Read telemetry for 10 seconds
fprintf('\nReading telemetry for 10 seconds...\n');
fprintf('Press Ctrl+C to stop early\n\n');

duration = 10; % seconds
startTime = tic;

% Preallocate data arrays
maxSamples = 1000;
timeData = zeros(maxSamples, 1);
altitudeData = zeros(maxSamples, 1);
speedData = zeros(maxSamples, 1);
verticalSpeedData = zeros(maxSamples, 1);
headingData = zeros(maxSamples, 1);
pitchData = zeros(maxSamples, 1);
rollData = zeros(maxSamples, 1);
sampleCount = 0;

while toc(startTime) < duration
    % Get telemetry
    telemetry = bridge.getTelemetry();
    
    % Store data
    sampleCount = sampleCount + 1;
    if sampleCount <= maxSamples
        timeData(sampleCount) = toc(startTime);
        altitudeData(sampleCount) = telemetry.altitude;
        speedData(sampleCount) = telemetry.speed;
        verticalSpeedData(sampleCount) = telemetry.vertical_speed;
        headingData(sampleCount) = telemetry.heading;
        pitchData(sampleCount) = telemetry.pitch;
        rollData(sampleCount) = telemetry.roll;
    end
    
    % Display current values
    fprintf('Altitude: %8.2f m | Speed: %8.2f m/s | V/S: %8.2f m/s\n', ...
        telemetry.altitude, telemetry.speed, telemetry.vertical_speed);
    fprintf('Heading: %7.2f° | Pitch: %7.2f° | Roll: %7.2f°\n', ...
        telemetry.heading, telemetry.pitch, telemetry.roll);
    
    pause(0.1); % 10 Hz update rate
end

% Trim data arrays
timeData = timeData(1:sampleCount);
altitudeData = altitudeData(1:sampleCount);
speedData = speedData(1:sampleCount);
verticalSpeedData = verticalSpeedData(1:sampleCount);
headingData = headingData(1:sampleCount);
pitchData = pitchData(1:sampleCount);
rollData = rollData(1:sampleCount);

%% Plot results
figure('Name', 'KSP Telemetry', 'Position', [100, 100, 1200, 600]);

subplot(3,1,1);
plot(timeData, altitudeData, 'b-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Altitude (m)');
title('Altitude vs Time');
grid on;

subplot(3,1,2);
plot(timeData, speedData, 'r-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Speed (m/s)');
title('Speed vs Time');
grid on;

subplot(3,1,3);
plot(timeData, verticalSpeedData, 'g-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Vertical Speed (m/s)');
title('Vertical Speed vs Time');
grid on;

%% Disconnect
bridge.disconnect();
fprintf('\nExample complete!\n');
