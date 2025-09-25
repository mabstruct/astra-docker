# ROSBot YOLO Project - Quick Reference Guide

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