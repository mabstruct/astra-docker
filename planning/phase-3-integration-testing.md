# Phase 3: Integration Testing & Validation

## Objective
Validate end-to-end object detection pipeline from camera input to YOLO detection output, ensuring all container services work together correctly.

## Prerequisites
- Phase 2 completed successfully (yolo_ros container running)
- All 5 containers operational
- SSH access to ROSBot for monitoring

## Phase 3 Testing Strategy

### 3.1: Individual Service Validation
### 3.2: Inter-Service Communication Testing  
### 3.3: End-to-End Pipeline Validation
### 3.4: Performance Baseline Establishment
### 3.5: Stability Testing

---

## Phase 3.1: Individual Service Validation

### Step 3.1.1: Camera Service Test
```bash
# Verify Astra camera functionality
docker exec -it astra bash -c "
source /opt/ros/humble/setup.bash
ros2 topic list | grep camera
"

# Expected topics:
# /camera/color/image_raw
# /camera/depth/image_raw (if depth enabled)
# /camera/color/camera_info
# /camera/depth/camera_info

# Test image publication
docker exec -it astra bash -c "
source /opt/ros/humble/setup.bash  
ros2 topic hz /camera/color/image_raw --window 10
"
# Target: >5 Hz sustained rate

# Check image properties
docker exec -it astra bash -c "
source /opt/ros/humble/setup.bash
ros2 topic echo /camera/color/image_raw --field encoding --once
ros2 topic echo /camera/color/image_raw --field width --once  
ros2 topic echo /camera/color/image_raw --field height --once
"
# Expected: encoding=bgr8, width=640, height=480 (or similar)
```

### Step 3.1.2: YOLO Service Test
```bash
# Verify YOLO node functionality
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash
source /ws/install/setup.bash
ros2 node list | grep yolo
"
# Expected: /yolo/yolo_node, /yolo/debug_node

# Check YOLO topics
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash  
source /ws/install/setup.bash
ros2 topic list | grep yolo
"
# Expected: /yolo/detections, /yolo/debug_image

# Test YOLO model loading
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash
source /ws/install/setup.bash  
ros2 service list | grep yolo
"
# Should show lifecycle services for yolo nodes
```

### Step 3.1.3: Hardware Services Test
```bash
# Test micro-ROS agent
docker exec -it microros bash -c "
source /opt/ros/humble/setup.bash
ros2 topic list | grep -E '(battery|imu|odom)' | head -5
"

# Test ROSBot base
docker exec -it rosbot bash -c "  
source /opt/ros/humble/setup.bash
ros2 topic list | grep cmd_vel
"

# Test LIDAR
docker exec -it rplidar bash -c "
source /opt/ros/humble/setup.bash
ros2 topic hz /scan --window 5  
"
# Target: >8 Hz LIDAR scan rate
```

---

## Phase 3.2: Inter-Service Communication Testing

### Step 3.2.1: Camera → YOLO Data Flow
```bash
# Monitor camera topic from YOLO container perspective
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash
source /ws/install/setup.bash
ros2 topic echo /camera/color/image_raw --field header.stamp --once
"
# Should receive image message within 5 seconds

# Test image reception rate at YOLO container
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash  
source /ws/install/setup.bash
timeout 30s ros2 topic hz /camera/color/image_raw
"
# Should show consistent publication rate
```

### Step 3.2.2: YOLO Processing Test
```bash
# Monitor detection output
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash
source /ws/install/setup.bash  
timeout 60s ros2 topic echo /yolo/detections --field detections.size --once
"
# Should show number of detections (may be 0 if no objects visible)

# Check detection message structure
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash
source /ws/install/setup.bash
ros2 interface show yolo_msgs/msg/DetectionArray
"
```

### Step 3.2.3: Network Connectivity Matrix
```bash
# Create connectivity test script
cat > /tmp/network_test.sh << 'EOF'
#!/bin/bash
echo "=== Container Network Connectivity Test ==="
containers=("astra" "yolo_ros" "rosbot" "microros" "rplidar")

for container in "${containers[@]}"; do
  echo "Testing from $container:"
  docker exec -it $container bash -c "
    source /opt/ros/humble/setup.bash 2>/dev/null || true
    ros2 topic list 2>/dev/null | wc -l
  " 2>/dev/null || echo "  FAILED: Cannot access $container"
done
EOF

chmod +x /tmp/network_test.sh
/tmp/network_test.sh
```

---

## Phase 3.3: End-to-End Pipeline Validation

### Step 3.3.1: Detection Pipeline Test
```bash
# Full pipeline monitoring script
cat > /tmp/e2e_test.sh << 'EOF'
#!/bin/bash
echo "=== End-to-End Detection Pipeline Test ==="

echo "1. Camera input rate:"
timeout 10s docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
ros2 topic hz /camera/color/image_raw --window 5
" 2>/dev/null

echo -e "\n2. Detection output:"  
timeout 15s docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
ros2 topic echo /yolo/detections --once  
" 2>/dev/null

echo -e "\n3. Detection rate:"
timeout 30s docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash  
ros2 topic hz /yolo/detections --window 10
" 2>/dev/null

echo -e "\n4. Debug image output:"
timeout 10s docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
ros2 topic hz /yolo/debug_image --window 3
" 2>/dev/null
EOF

chmod +x /tmp/e2e_test.sh
/tmp/e2e_test.sh
```

### Step 3.3.2: Object Detection Validation
```bash
# Place test object in camera view and verify detection
echo "=== Object Detection Verification ==="
echo "Place a recognizable object (bottle, person, chair) in camera view"
echo "Press Enter when ready..."
read

# Capture detection samples
docker exec -it yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
echo 'Capturing 3 detection samples...'
for i in {1..3}; do
  echo \"Sample \$i:\"
  timeout 10s ros2 topic echo /yolo/detections --field detections --once 2>/dev/null | head -10
  sleep 2
done
"
```

---

## Phase 3.4: Performance Baseline Establishment

### Step 3.4.1: System Resource Monitoring
```bash
# Create resource monitoring script
cat > /tmp/resource_monitor.sh << 'EOF'
#!/bin/bash
echo "=== System Resource Baseline ==="

echo "CPU Usage:"
top -bn1 | grep "Cpu(s)" | awk '{print $2}' | cut -d'%' -f1

echo -e "\nMemory Usage:"  
free -h

echo -e "\nDocker Resource Usage:"
docker stats --no-stream --format "table {{.Container}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}"

echo -e "\nStorage Usage:"
df -h /
docker system df

echo -e "\nNetwork Traffic (5 second sample):"
timeout 5s iftop -t -s 5 2>/dev/null || echo "iftop not available"
EOF

chmod +x /tmp/resource_monitor.sh
/tmp/resource_monitor.sh
```

### Step 3.4.2: Detection Performance Metrics
```bash
# Measure detection latency and throughput
cat > /tmp/performance_test.sh << 'EOF'
#!/bin/bash
echo "=== Detection Performance Test ==="

echo "Camera FPS:"
docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
timeout 20s ros2 topic hz /camera/color/image_raw --window 20
" 2>/dev/null

echo -e "\nDetection FPS:"  
docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
timeout 30s ros2 topic hz /yolo/detections --window 30  
" 2>/dev/null

echo -e "\nProcessing Latency Test:"
docker exec yolo_ros bash -c "
source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
python3 -c \"
import time
import rclpy
from sensor_msgs.msg import Image
from yolo_msgs.msg import DetectionArray

rclpy.init()
node = rclpy.create_node('latency_test')

timestamps = []
def img_cb(msg): 
    timestamps.append(('img', time.time(), msg.header.stamp.sec + msg.header.stamp.nanosec/1e9))
def det_cb(msg):
    timestamps.append(('det', time.time(), msg.header.stamp.sec + msg.header.stamp.nanosec/1e9))

node.create_subscription(Image, '/camera/color/image_raw', img_cb, 10)  
node.create_subscription(DetectionArray, '/yolo/detections', det_cb, 10)

print('Measuring latency for 10 seconds...')
rclpy.spin_once(node, timeout_sec=10)
print(f'Collected {len(timestamps)} events')
\"
" 2>/dev/null
EOF

chmod +x /tmp/performance_test.sh  
/tmp/performance_test.sh
```

---

## Phase 3.5: Stability Testing

### Step 3.5.1: Short-term Stability (30 minutes)
```bash
# Run 30-minute stability test
echo "=== 30-minute Stability Test Starting ==="
echo "Start time: $(date)"

# Monitor for container crashes/restarts
initial_containers=$(docker ps --format "{{.Names}}" | sort)
echo "Initial containers: $initial_containers"

# Background monitoring
(
  for i in {1..30}; do
    sleep 60
    echo "Minute $i: $(date)"
    
    # Check container health
    current_containers=$(docker ps --format "{{.Names}}" | sort)
    if [ "$initial_containers" != "$current_containers" ]; then
      echo "ALERT: Container change detected!"
      echo "Expected: $initial_containers"  
      echo "Current:  $current_containers"
    fi
    
    # Check detection rate
    docker exec yolo_ros timeout 5s bash -c "
      source /opt/ros/humble/setup.bash && source /ws/install/setup.bash  
      ros2 topic hz /yolo/detections --window 1 --once 2>/dev/null
    " || echo "WARNING: Detection check failed at minute $i"
    
    # Check memory usage
    mem_usage=$(free | awk 'FNR==2{printf "%.0f", $3/($3+$4)*100}')
    if [ "$mem_usage" -gt 85 ]; then
      echo "WARNING: High memory usage: ${mem_usage}%"
    fi
  done
  echo "30-minute test completed: $(date)"
) &

# Store PID for stopping if needed
echo $! > /tmp/stability_test.pid
echo "Stability test running in background (PID: $(cat /tmp/stability_test.pid))"
echo "Monitor with: tail -f /var/log/stability_test.log"
```

### Step 3.5.2: Load Testing
```bash
# Generate detection load by moving objects in camera view
cat > /tmp/load_test.sh << 'EOF' 
#!/bin/bash
echo "=== Detection Load Test ==="
echo "This test measures performance under varying detection loads"
echo "Move objects in/out of camera view during test"

for load_level in "Low (0-2 objects)" "Medium (3-5 objects)" "High (6+ objects)"; do
  echo -e "\n=== $load_level ==="
  echo "Set up scene with appropriate number of detectable objects"
  echo "Press Enter when ready..."
  read
  
  echo "Measuring performance for 60 seconds..."
  timeout 60s docker exec yolo_ros bash -c "
    source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
    
    # Sample detection rate
    echo 'Detection Rate:'
    timeout 30s ros2 topic hz /yolo/detections --window 30 &
    
    # Sample CPU usage  
    echo 'CPU Usage:'
    top -bn1 | grep 'yolo_ros' | awk '{print \$9\"%\"}' &
    
    wait
  " 2>/dev/null
done
EOF

chmod +x /tmp/load_test.sh
/tmp/load_test.sh
```

---

## Phase 3 Success Criteria

### Integration Success ✅
- [ ] All 5 containers running continuously >30 minutes
- [ ] Camera publishes images at >5 Hz consistently  
- [ ] YOLO publishes detections at >0.5 Hz when objects present
- [ ] No container restarts or crashes during stability test
- [ ] Memory usage remains <80% under normal load
- [ ] Detection latency <3 seconds from image capture to detection output

### Performance Baselines 📊
- **Camera Input Rate**: _____ Hz (target: >5 Hz)
- **Detection Output Rate**: _____ Hz (target: >0.5 Hz) 
- **Processing Latency**: _____ seconds (target: <3s)
- **Memory Usage**: ____% (target: <80%)
- **CPU Usage**: ____% per container (target: <70% total)
- **Storage Usage**: _____ GB (target: <28GB)

### Integration Warnings ⚠️
- Detection rate <0.1 Hz (performance issue)
- Memory usage >85% (resource constraint)
- Frequent container restarts (stability issue)
- Detection latency >5 seconds (processing bottleneck)

## Troubleshooting Common Integration Issues

### Issue: No Detection Messages  
**Symptoms**: Camera working, YOLO container healthy, no `/yolo/detections` output
**Diagnosis**:
```bash
# Check YOLO node status
docker exec yolo_ros bash -c "source /opt/ros/humble/setup.bash && source /ws/install/setup.bash && ros2 node info /yolo/yolo_node"

# Check image subscription
docker exec yolo_ros bash -c "source /opt/ros/humble/setup.bash && source /ws/install/setup.bash && ros2 topic info /camera/color/image_raw"
```

### Issue: Low Detection Rate
**Symptoms**: Detections work but very slow (<0.1 Hz)
**Solutions**:
- Reduce model size: `model:=yolov8n.pt` 
- Lower resolution: `imgsz_height:=320 imgsz_width:=320`
- Increase threshold: `threshold:=0.7`

### Issue: Container Memory Issues
**Symptoms**: OOM kills, high memory usage warnings
**Solutions**:
- Disable unused services temporarily
- Reduce YOLO model complexity
- Add swap space (if storage allows)

---

**Phase 3 Status**: Ready after Phase 2 completion
**Duration**: 2-3 hours for full validation
**Next Phase**: Phase 4 (Performance Optimization) or Phase 5 (Fallback) based on results