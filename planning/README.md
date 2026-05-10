# ROSBot YOLO Project - Quick Reference Guide

## Start/Stop Cheatsheet

```bash
# START (robot base + lidar)
ssh rosbot-ai
cd ~/husarion_ws
export LIDAR_SERIAL=/dev/ttyUSB0
docker compose up -d microros rosbot rplidar
# Check /scan right away (15s after start). If not publishing yet, retry every 30s.
# DDS discovery sometimes takes minutes after a cold boot, but often works immediately.
docker exec rplidar bash -lc 'source /opt/ros/humble/setup.bash && timeout 15 ros2 topic hz /scan --window 5'
# If no data, wait 30s and retry. Only escalate after 10+ minutes of no output.

# STOP (all compose services)
ssh rosbot-ai
cd ~/husarion_ws
docker compose down
docker ps --format 'table {{.Names}}\t{{.Status}}'
```

Notes:
- If your compose directory is not `~/husarion_ws`, run the same commands in the directory containing `compose.yaml`.
- If `/scan` is missing, restart LiDAR with explicit mapping: `LIDAR_SERIAL=/dev/ttyUSB0 docker compose up -d rplidar`.

## Project Structure
```
/Users/mab/dev/ros_ws/
├── planning/                          # 📋 This directory - project planning docs
│   ├── rosbot-yolo-deployment-plan.md # Overall project plan & analysis
│   ├── phase-1-diagnostic.md          # SSH diagnostic procedures  
│   ├── phase-2-image-deployment.md    # Container image deployment
│   ├── phase-3-integration-testing.md # End-to-end validation
│   └── phase-4-5-optimization-fallback.md # Performance & alternatives
├── src/
│   ├── yolo_cpu/                     # 🎯 Custom ROSBot container
│   │   └── Dockerfile.yolo_cpu       # CPU-optimized YOLO container
│   └── yolo_ros/                     # 📦 Upstream YOLO package
├── rosbot_config/                    # 🤖 ROSBot deployment config
│   ├── compose.yaml                  # Container orchestration
│   └── effective-compose.yaml        # Currently running config
└── rosmac_config/                    # 💻 Development machine config
    └── setup.sh                     # Cross-platform ROS networking
```

## Current Status: 🔴 CRITICAL ISSUES

### ⚠️ Primary Problem
**yolo_ros container not running** - Object detection completely non-functional

### 🔍 Key Findings
- Only 4/5 containers active (missing yolo_ros)
- `yolo_ros_cpu:local` image likely missing on robot
- Dependency conflicts between Husarion containers and modern YOLO stack

### 🎯 Success Criteria  
- [ ] All 5 containers running stably
- [ ] `/yolo/detections` topic publishing >1 Hz
- [ ] System memory usage <80%
- [ ] Storage usage <28GB

## Quick Command Reference

### 🔧 Development Machine Commands
```bash
# Build custom yolo_cpu container
docker build -f src/yolo_cpu/Dockerfile.yolo_cpu -t yolo_ros_cpu:local .

# Prepare for robot deployment  
docker save yolo_ros_cpu:local | gzip > yolo_cpu_image.tar.gz

# Setup cross-platform ROS networking
source rosmac_config/setup.sh
```

### 🤖 ROSBot Commands (SSH Required)
```bash
# System diagnostics
docker ps -a                    # Check container status
docker images yolo_ros_cpu:local # Verify image exists
df -h                           # Check storage usage
free -h                         # Check memory usage

# Container management
docker compose up yolo_ros      # Start YOLO container
docker logs yolo_ros --follow   # Monitor container logs
docker compose restart yolo_ros # Restart if needed

# ROS topic testing
docker exec -it astra ros2 topic list | grep camera
docker exec -it yolo_ros ros2 topic list | grep yolo
ros2 topic hz /yolo/detections  # Check detection rate
```

## HOWTO Start Robot + LiDAR (Repeatable)

Use this sequence when you want the base robot stack up and want to confirm LiDAR is publishing `/scan`.

```bash
# 1) Connect using the configured SSH alias/key
ssh rosbot-ai

# 2) Go to the directory that contains compose.yaml
# Common location in this project:
cd ~/husarion_ws

# 3) Ensure LiDAR serial mapping is set (or present in .env)
export LIDAR_SERIAL=/dev/ttyUSB0

# 4) Start core services (robot + lidar; add astra/yolo as needed)
docker compose up -d microros rosbot rplidar

# 5) Verify rplidar container status
docker ps --filter name=rplidar --format 'table {{.Names}}\t{{.Status}}'

# 6) Verify LiDAR topic exists and is publishing
# Check right away — it often works immediately.
# If not publishing, wait 30s and retry. DDS discovery can occasionally
# take several minutes after a cold boot, but usually starts quickly.
docker exec rplidar bash -lc 'source /opt/ros/humble/setup.bash && ros2 topic list | grep -E ^/scan$'
docker exec rplidar bash -lc 'source /opt/ros/humble/setup.bash && timeout 15 ros2 topic hz /scan --window 5'
```

Expected result: `/scan` appears and publishes around ~10-12 Hz.  
**If not publishing yet**: Wait 30 seconds and retry step 6. DDS discovery can occasionally take several minutes after a cold boot but often works on the first try. Only escalate after 10+ minutes of no output.

If `rplidar` is up but `/scan` is still missing after 10+ minutes, restart only LiDAR with explicit serial mapping:

```bash
docker compose down rplidar
LIDAR_SERIAL=/dev/ttyUSB0 docker compose up -d rplidar
docker logs rplidar --tail 80
```

## HOWTO Stop Robot + Containers (Repeatable)

Use this to cleanly stop the running ROSBot stack from the compose project.

```bash
# 1) Connect to the robot
ssh rosbot-ai

# 2) Go to the compose project directory
cd ~/husarion_ws

# 3) Stop and remove compose-managed containers + network
docker compose down

# 4) Verify no containers are still running
docker ps --format 'table {{.Names}}\t{{.Status}}'
```

Optional: stop only LiDAR service (keep other services running):

```bash
docker compose stop rplidar
docker compose rm -f rplidar
```

### 🔌 Network Testing
```bash
# Test camera topics
ros2 topic echo /camera/color/image_raw --once
ros2 topic hz /camera/color/image_raw

# Test YOLO functionality  
ros2 topic echo /yolo/detections --once
ros2 topic hz /yolo/detections
```

## Phase Execution Order

### 🚨 Phase 1: Immediate Diagnostic (REQUIRED FIRST)
**SSH to robot + run diagnostic commands**
- ⏱️ Duration: 15-30 minutes  
- 🎯 Goal: Identify exact failure mode
- 📋 Checklist: Container status, image availability, resource usage

### 🚀 Phase 2: Image Deployment  
**Deploy yolo_ros_cpu:local to robot**
- ⏱️ Duration: 30-60 minutes
- 🎯 Goal: Get yolo_ros container running
- 📋 Routes: 2A (Image Transfer) or 2B (Container Fix)

### ✅ Phase 3: Integration Testing
**Validate end-to-end detection pipeline**  
- ⏱️ Duration: 2-3 hours
- 🎯 Goal: Functional object detection
- 📋 Tests: Individual services, data flow, stability

### ⚡ Phase 4: Performance Optimization
**Tune for ARM CPU constraints**
- ⏱️ Duration: 1-2 hours  
- 🎯 Goal: Acceptable performance/accuracy
- 📋 Targets: >1 Hz detection, <80% memory

### 🔄 Phase 5: Fallback Strategies  
**Alternative architectures if local processing fails**
- ⏱️ Duration: Variable
- 🎯 Goal: Working solution via remote/hybrid processing
- 📋 Options: Remote YOLO, translation nodes, hybrid edge

## Container Architecture

### 🏗️ Target Stack (5 containers)
```
microros     ← Hardware bridge (464MB)
rosbot       ← Robot control (1.16GB) 
astra        ← Camera feed (1.66GB)
rplidar      ← LIDAR data (448MB)
yolo_ros     ← Object detection (2.98GB) 🎯 PROBLEM AREA
```

### 🔗 Data Flow
```
Astra Camera → /camera/color/image_raw → yolo_ros → /yolo/detections
```

### 📊 Resource Constraints
- **Storage**: 32GB total (keep <28GB used)
- **CPU**: ARM processor (no GPU)
- **Memory**: Limit containers to <75% total RAM
- **Network**: FastRTPS inter-container communication

## Troubleshooting Quick Fixes

### 🐛 Container Won't Start
```bash
# Check image exists
docker images yolo_ros_cpu:local

# Check logs for specific error
docker logs yolo_ros 2>&1 | tail -20

# Try manual startup
docker run -it --rm yolo_ros_cpu:local bash
```

### 🔗 No Camera Topics  
```bash
# Verify Astra container
docker exec -it astra ros2 topic list | grep camera
docker restart astra
```

### 💾 Storage Issues
```bash
# Clean Docker system  
docker system prune -f
docker image prune -f

# Check large files
du -sh /var/lib/docker/*
```

### 🧠 Memory Problems
```bash
# Check container memory usage
docker stats --no-stream

# Add swap if needed (use sparingly)
sudo swapon --show
```

## Emergency Contacts & Resources

### 📚 Documentation
- [Ultralytics YOLO Docs](https://docs.ultralytics.com/)
- [ROS 2 Humble Docs](https://docs.ros.org/en/humble/)
- [Husarion ROSBot Docs](https://husarion.com/manuals/rosbot/)

### 🆘 Fallback Options
1. **Remote Processing**: Run YOLO on development machine
2. **Cloud Processing**: Use external YOLO API service
3. **Simplified Detection**: Switch to lighter detection library
4. **Manual Override**: Disable YOLO, use manual object identification

---
**⚡ Next Action**: Execute Phase 1 diagnostic via SSH to ROSBot
**🎯 Success Definition**: Functional object detection at >1 Hz
**🔄 Last Updated**: September 24, 2025
