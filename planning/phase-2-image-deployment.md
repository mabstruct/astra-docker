# Phase 2: Image Deployment & Container Fixes

## Objective
Deploy yolo_ros_cpu:local image to ROSBot and resolve container startup issues based on Phase 1 diagnostic results.

## Phase 2 Branching Strategy

### Phase 2A: Image Transfer (Most Likely Scenario)
**Trigger**: yolo_ros_cpu:local image not found on robot
**Solution**: Transfer pre-built image to avoid building on constrained robot

### Phase 2B: Container Runtime Fix  
**Trigger**: Image exists but container won't start/stay running
**Solution**: Debug and fix dependency conflicts or configuration issues

---

## Phase 2A: Image Transfer Deployment

### Prerequisites
- Development machine with built yolo_ros_cpu:local image
- SSH access to ROSBot
- Sufficient bandwidth for ~3GB transfer
- Temporary storage space on robot

### Step 2A.1: Prepare Image on Development Machine
```bash
# Verify image exists locally
docker images yolo_ros_cpu:local

# Create compressed image archive (reduces transfer size)
docker save yolo_ros_cpu:local | gzip > yolo_cpu_image.tar.gz

# Check compressed size (should be ~1-2GB)
ls -lh yolo_cpu_image.tar.gz

# Optional: Test image integrity
gunzip -t yolo_cpu_image.tar.gz
```

### Step 2A.2: Transfer Image to Robot
```bash
# Method 1: Direct SCP transfer (recommended)
scp yolo_cpu_image.tar.gz rosbot@<robot-ip>:~/

# Method 2: Transfer via USB (if network slow)
# Copy to USB drive, then on robot:
# sudo mount /dev/sda1 /mnt && cp /mnt/yolo_cpu_image.tar.gz ~/

# Verify transfer
ssh rosbot@<robot-ip> "ls -lh ~/yolo_cpu_image.tar.gz"
```

### Step 2A.3: Load Image on Robot
```bash
# Connect to robot
ssh rosbot@<robot-ip>

# Load image into Docker
docker load < yolo_cpu_image.tar.gz

# Verify image loaded
docker images yolo_ros_cpu:local

# Clean up transfer file (save space)
rm yolo_cpu_image.tar.gz

# Verify image integrity
docker run --rm yolo_ros_cpu:local python3 -c "import ultralytics; print('YOLO import OK')"
```

### Step 2A.4: Start yolo_ros Container
```bash
# Navigate to compose directory
cd /path/to/compose/directory

# Start only yolo_ros service for testing
docker compose up yolo_ros --detach

# Check container status
docker ps | grep yolo_ros
docker logs yolo_ros --follow
```

**Expected Success**: Container starts, logs show ROS initialization, no immediate crashes

---

## Phase 2B: Container Runtime Debugging

### Prerequisites  
- yolo_ros_cpu:local image exists on robot
- Container starts but fails or crashes
- Access to container logs and diagnostics

### Step 2B.1: Analyze Container Logs
```bash
# Get detailed logs from failed container
docker logs yolo_ros --timestamps

# Look for specific error patterns:
# - ImportError: numpy version conflicts
# - cv_bridge errors: OpenCV compatibility  
# - ROS launch failures: missing dependencies
# - Topic subscription errors: network/timing issues

# Check container exit code
docker ps -a | grep yolo_ros
```

### Step 2B.2: Interactive Container Debugging
```bash
# Start container in interactive mode (bypass launch command)
docker run -it --rm \
  --network husarion_ws_default \
  -e RMW_IMPLEMENTATION=rmw_fastrtps_cpp \
  -e ROS_DOMAIN_ID=0 \
  yolo_ros_cpu:local \
  bash

# Inside container - test dependencies
source /opt/ros/humble/setup.bash
source /ws/install/setup.bash

# Test Python imports
python3 -c "import numpy; print(f'NumPy: {numpy.__version__}')"
python3 -c "import cv2; print(f'OpenCV: {cv2.__version__}')" 
python3 -c "import ultralytics; print('YOLO OK')"
python3 -c "from cv_bridge import CvBridge; print('cv_bridge OK')"

# Test ROS functionality
ros2 topic list
ros2 node list

# Test YOLO launch manually
ros2 launch yolo_bringup yolov8.launch.py model:=yolov8n.pt device:=cpu input_image_topic:=/camera/color/image_raw use_3d:=False
```

### Step 2B.3: Common Issue Resolution

#### Issue: NumPy Version Conflict
```bash
# Symptoms: cv_bridge import fails, numpy ABI errors
# Solution: Verify container uses pinned numpy 1.26.4

# Check numpy version in container
python3 -c "import numpy; print(numpy.__version__)"

# If wrong version, rebuild image with better pinning
# Update Dockerfile.yolo_cpu with stricter constraints
```

#### Issue: ROS Network Connectivity
```bash
# Symptoms: Cannot see other containers' topics
# Solution: Verify network and RMW configuration

# Check network membership
docker network ls
docker inspect husarion_ws_default

# Verify RMW environment
echo $RMW_IMPLEMENTATION  # Should be rmw_fastrtps_cpp
echo $ROS_DOMAIN_ID       # Should be 0

# Test inter-container communication
ros2 topic echo /camera/color/image_raw --once
```

#### Issue: Camera Topic Subscription
```bash
# Symptoms: YOLO node starts but no camera data
# Solution: Debug image topic format/timing

# Check camera topic details
ros2 topic info /camera/color/image_raw
ros2 interface show sensor_msgs/msg/Image

# Test topic subscription manually
ros2 topic echo /camera/color/image_raw --field encoding
ros2 topic hz /camera/color/image_raw
```

### Step 2B.4: Configuration Tuning
```bash
# If container starts but performance issues:

# Reduce model complexity
# Edit compose.yaml:
model:=yolov8n.pt  # Smallest model

# Reduce image resolution
imgsz_height:=320 imgsz_width:=320

# Increase detection threshold
threshold:=0.7

# Disable 3D processing (already done)
use_3d:=False
```

---

## Phase 2 Success Validation

### Validation Steps
```bash
# 1. Container health check
docker ps | grep yolo_ros
# Should show "Up" status, not restarting

# 2. ROS topic verification
docker exec -it yolo_ros bash -c "source /opt/ros/humble/setup.bash && source /ws/install/setup.bash && ros2 topic list | grep yolo"
# Should show: /yolo/detections, /yolo/debug_image

# 3. Data flow test
docker exec -it yolo_ros bash -c "source /opt/ros/humble/setup.bash && source /ws/install/setup.bash && ros2 topic hz /yolo/detections"
# Should show >0.1 Hz publication rate

# 4. Integration test
ros2 topic echo /yolo/detections --once
# Should receive detection message within 10 seconds
```

### Success Criteria ✅
- [ ] yolo_ros container running and healthy
- [ ] `/yolo/detections` topic exists and publishes
- [ ] No container restart loops for >5 minutes  
- [ ] Detection messages contain valid bounding boxes
- [ ] System memory usage <75%
- [ ] No critical errors in container logs

### Failure Indicators ❌
- Container immediately crashes/restarts
- ImportError messages in logs
- No YOLO topics visible from other containers
- Memory usage >90% causing OOM kills

## Troubleshooting Guide

### Problem: Image Transfer Fails
**Symptoms**: SCP timeout, "No space left on device"
**Solutions**:
1. Check robot storage: `df -h`
2. Clean Docker: `docker system prune -f`
3. Use USB transfer method
4. Transfer during low network usage hours

### Problem: Image Load Fails  
**Symptoms**: "Error loading image", corrupted archive
**Solutions**:
1. Verify archive integrity: `gunzip -t yolo_cpu_image.tar.gz`
2. Re-create archive from development machine
3. Check robot Docker daemon status: `sudo systemctl status docker`

### Problem: Container Network Issues
**Symptoms**: Cannot connect to other containers
**Solutions**:
1. Verify network exists: `docker network inspect husarion_ws_default`
2. Restart Docker daemon: `sudo systemctl restart docker`
3. Recreate network: `docker compose down && docker compose up`

---

**Phase 2 Status**: Ready for execution after Phase 1 diagnostic
**Decision Point**: Route to 2A or 2B based on Phase 1 findings
**Next Phase**: Phase 3 (Integration Testing) upon successful container deployment