% Example: Step Response System Identification
% This script applies step inputs to throttle and records the altitude
% response for system identification purposes

clear all; close all; clc;

%% Configuration
STEP_DURATION = 30;      % Duration of each step (seconds)
THROTTLE_LEVELS = [0.3, 0.5, 0.7]; % Throttle levels to test
SAMPLING_RATE = 10;      % Hz

fprintf('=================================================\n');
fprintf('KSP System Identification - Step Response Test\n');
fprintf('=================================================\n\n');

%% Connect to KSP Bridge
fprintf('Connecting to KSP Bridge...\n');
bridge = KSPBridge('localhost', 5555);
bridge.connect();

info = bridge.getVesselInfo();
fprintf('Testing vessel: %s\n', info.name);
fprintf('Initial mass: %.2f kg\n\n', info.mass);

% Enable SAS for stability
bridge.setSAS(true);

%% Record initial state
fprintf('Recording initial state...\n');
initialState = bridge.getTelemetry();
initialAltitude = initialState.altitude;
fprintf('Initial altitude: %.2f m\n\n', initialAltitude);

%% Collect step response data
nSteps = length(THROTTLE_LEVELS);
dt = 1/SAMPLING_RATE;

fprintf('Starting step response tests...\n');
fprintf('Number of steps: %d\n', nSteps);
fprintf('Step duration: %d seconds\n', STEP_DURATION);
fprintf('Total test time: ~%d seconds\n\n', nSteps * STEP_DURATION);

% Preallocate data storage
maxSamples = nSteps * STEP_DURATION * SAMPLING_RATE + 100;
dataTime = zeros(maxSamples, 1);
dataAltitude = zeros(maxSamples, 1);
dataSpeed = zeros(maxSamples, 1);
dataVerticalSpeed = zeros(maxSamples, 1);
dataThrottle = zeros(maxSamples, 1);
dataPitch = zeros(maxSamples, 1);
sampleIdx = 0;

startTime = tic;

try
    % Apply each throttle step
    for stepIdx = 1:nSteps
        throttle = THROTTLE_LEVELS(stepIdx);
        bridge.setThrottle(throttle);
        
        fprintf('Step %d/%d: Throttle = %.2f\n', stepIdx, nSteps, throttle);
        
        stepStartTime = toc(startTime);
        
        % Collect data for this step
        while toc(startTime) - stepStartTime < STEP_DURATION
            loopStart = tic;
            
            % Get telemetry
            telemetry = bridge.getTelemetry();
            
            % Store data
            sampleIdx = sampleIdx + 1;
            if sampleIdx <= maxSamples
                dataTime(sampleIdx) = toc(startTime);
                dataAltitude(sampleIdx) = telemetry.altitude;
                dataSpeed(sampleIdx) = telemetry.speed;
                dataVerticalSpeed(sampleIdx) = telemetry.vertical_speed;
                dataThrottle(sampleIdx) = throttle;
                dataPitch(sampleIdx) = telemetry.pitch;
            end
            
            % Display status
            if mod(sampleIdx, SAMPLING_RATE) == 0  % Update display every second
                fprintf('  t=%5.1fs | Alt: %7.1f m | V/S: %6.2f m/s\n', ...
                    toc(startTime), telemetry.altitude, telemetry.vertical_speed);
            end
            
            % Maintain sampling rate
            elapsedTime = toc(loopStart);
            if elapsedTime < dt
                pause(dt - elapsedTime);
            end
        end
        
        fprintf('  Step %d complete\n\n', stepIdx);
    end
    
catch ME
    fprintf('Test interrupted: %s\n', ME.message);
end

%% Shutdown
fprintf('Shutting down...\n');
bridge.setThrottle(0);
bridge.disconnect();

%% Process data
% Trim data arrays to actual size
dataTime = dataTime(1:sampleIdx);
dataAltitude = dataAltitude(1:sampleIdx);
dataSpeed = dataSpeed(1:sampleIdx);
dataVerticalSpeed = dataVerticalSpeed(1:sampleIdx);
dataThrottle = dataThrottle(1:sampleIdx);
dataPitch = dataPitch(1:sampleIdx);

% Normalize altitude to show relative change
dataAltitudeRelative = dataAltitude - initialAltitude;

fprintf('\nData collection complete!\n');
fprintf('Total samples: %d\n', sampleIdx);
fprintf('Test duration: %.1f seconds\n', dataTime(end));

%% Plot results
figure('Name', 'System Identification - Step Response', ...
    'Position', [100, 100, 1400, 900]);

% Plot 1: Input (Throttle)
subplot(4,1,1);
stairs(dataTime, dataThrottle, 'k-', 'LineWidth', 2);
xlabel('Time (s)');
ylabel('Throttle');
title('Input: Throttle Commands');
ylim([0, 1]);
grid on;

% Plot 2: Altitude Response
subplot(4,1,2);
plot(dataTime, dataAltitude, 'b-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Altitude (m)');
title('Output: Altitude Response');
grid on;

% Plot 3: Relative Altitude Change
subplot(4,1,3);
plot(dataTime, dataAltitudeRelative, 'r-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Altitude Change (m)');
title('Relative Altitude Change from Initial');
grid on;

% Plot 4: Vertical Speed
subplot(4,1,4);
plot(dataTime, dataVerticalSpeed, 'g-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('Vertical Speed (m/s)');
title('Vertical Speed');
grid on;

%% Save data for further analysis
timestamp = datestr(now, 'yyyymmdd_HHMMSS');
filename = sprintf('step_response_data_%s.mat', timestamp);
save(filename, 'dataTime', 'dataAltitude', 'dataSpeed', ...
    'dataVerticalSpeed', 'dataThrottle', 'dataPitch', ...
    'initialAltitude', 'STEP_DURATION', 'THROTTLE_LEVELS', 'SAMPLING_RATE');

fprintf('\nData saved to: %s\n', filename);

%% Optional: System Identification (requires System Identification Toolbox)
if license('test', 'Identification_Toolbox')
    fprintf('\n=================================================\n');
    fprintf('System Identification Analysis\n');
    fprintf('=================================================\n\n');
    
    % Create iddata object
    % Output: altitude, Input: throttle
    sysData = iddata(dataAltitude, dataThrottle, dt);
    sysData.OutputName = 'Altitude';
    sysData.OutputUnit = 'm';
    sysData.InputName = 'Throttle';
    sysData.InputUnit = '';
    
    % Estimate transfer function (2nd order with delay)
    fprintf('Estimating transfer function model...\n');
    sys_tf = tfest(sysData, 2, 1, 'Ts', 0);
    
    fprintf('\nEstimated Transfer Function:\n');
    tf(sys_tf)
    
    % Estimate state-space model
    fprintf('\nEstimating state-space model...\n');
    sys_ss = ssest(sysData, 3);
    
    % Compare model fit
    figure('Name', 'Model Validation');
    compare(sysData, sys_tf, sys_ss);
    title('Model Validation: Measured vs Predicted');
    legend('Measured', 'Transfer Function', 'State-Space');
    
    % Save models
    save(filename, 'sys_tf', 'sys_ss', '-append');
    fprintf('\nModels saved to: %s\n', filename);
    
    % Display fit percentage
    results = compare(sysData, sys_tf, sys_ss);
    fprintf('\nModel Fit Quality:\n');
    fprintf('  Transfer Function: %.2f%% fit\n', results(1).Fit);
    fprintf('  State-Space: %.2f%% fit\n', results(2).Fit);
    
else
    fprintf('\nSystem Identification Toolbox not available.\n');
    fprintf('Data has been saved and can be analyzed separately.\n');
    fprintf('To perform system identification:\n');
    fprintf('  1. Load the data: load(''%s'')\n', filename);
    fprintf('  2. Create iddata: sysData = iddata(dataAltitude, dataThrottle, dt)\n');
    fprintf('  3. Estimate model: sys = tfest(sysData, 2, 1)\n');
end

fprintf('\n=================================================\n');
fprintf('System Identification Complete!\n');
fprintf('=================================================\n');
