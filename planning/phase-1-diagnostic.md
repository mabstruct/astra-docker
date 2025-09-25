# Phase 1: Immediate Diagnostic - ROSBot System Assessment

## Objective
Establish SSH connection to ROSBot and perform comprehensive system diagnostic to identify root causes of yolo_ros deployment failure.

## Prerequisites

### For Human Execution
- SSH credentials for ROSBot 2 PRO
- Network connectivity to robot
- Basic understanding of Docker and ROS 2 commands

### For AI Agent Mode (Recommended)
- **Setup Required**: Follow `ai-agent-setup.md` for automated SSH access
- **Key Benefits**: Structured JSON output, automated decision making, error handling
- **Quick Start**: Run `source ~/ai-agent-helpers.sh && ai_system_check` after setup

## Phase 1 Execution Steps

### Step 1: Initial System Access

#### Manual Method
```bash
# Connect to ROSBot
ssh rosbot@<robot-ip>

# Verify we're on the right system
uname -a
cat /etc/hostname
df -h  # Check storage immediately
```

#### AI Agent Method (Recommended)
```bash
# Using AI agent helpers (after setup)
source ~/ai-agent-helpers.sh
rosbot_ping                    # Test connectivity
ai_system_check               # Comprehensive system analysis
```

**Expected Output**:
- ARM-based system identification
- Available storage <28GB used
- ROSBot hostname confirmation
- **AI Agent**: Structured JSON diagnostic data in `/tmp/rosbot_diagnostic.json`

### Step 2: Container Status Assessment
```bash
# Check all container states
docker ps -a

# Expected containers:
# - microros (running)
# - rosbot (running) 
# - astra (running)
# - rplidar (running)
# - yolo_ros (??? - likely missing/failed)

# Check container resource usage
docker stats --no-stream

# Examine container logs
docker logs microros --tail 20
docker logs rosbot --tail 20  
docker logs astra --tail 20
docker logs rplidar --tail 20
docker logs yolo_ros --tail 50 2>&1 || echo "yolo_ros container not found"
```

**Key Indicators**:
- ✅ 4/5 containers running = image deployment issue
- ❌ <4 containers running = hardware/dependency issue  
- ⚠️ yolo_ros in restart loop = dependency conflict

### Step 3: Image Availability Check
```bash
# Check if yolo_cpu image exists
docker images | grep yolo

# Expected: yolo_ros_cpu:local should be present
# If missing, this confirms deployment gap

# Check image size vs available space
docker images --format "table {{.Repository}}\t{{.Tag}}\t{{.Size}}"

# Check Docker system usage
docker system df
```

**Decision Points**:
- **Image exists**: Proceed to Step 4 (runtime issues)
- **Image missing**: Jump to Phase 2 (image deployment)

### Step 4: ROS Topic Connectivity Test
```bash
# Check if camera is publishing
docker exec -it astra bash -c "source /opt/ros/humble/setup.bash && ros2 topic list"

# Look for: /camera/color/image_raw, /camera/depth/image_raw

# Test camera publishing rate
docker exec -it astra bash -c "source /opt/ros/humble/setup.bash && ros2 topic hz /camera/color/image_raw"

# Expected: >5 Hz publication rate

# Check for any yolo topics (if container running)
docker exec -it rosbot bash -c "source /opt/ros/humble/setup.bash && ros2 topic list | grep yolo" || echo "No YOLO topics found"
```

### Step 5: Dependency Conflict Detection
```bash
# If yolo_ros container exists, check dependencies
docker exec -it yolo_ros bash -c "python3 -c 'import numpy; print(f\"NumPy: {numpy.__version__}\")'" 2>&1 || echo "Cannot access yolo_ros"

# Check Husarion container numpy versions
docker exec -it astra bash -c "python3 -c 'import numpy; print(f\"Astra NumPy: {numpy.__version__}\")'" 2>&1 || echo "NumPy check failed"

# Check cv_bridge compatibility
docker exec -it astra bash -c "python3 -c 'from cv_bridge import CvBridge; print(\"cv_bridge OK\")'" 2>&1
```

### Step 6: Resource Utilization Analysis
```bash
# System resources
free -h
cat /proc/cpuinfo | grep "model name" | head -1
cat /proc/loadavg

# Storage breakdown
df -h /
du -sh /var/lib/docker
docker system df -v

# Network configuration  
docker network ls
ip addr show | grep -E "(docker|br-)"
```

### Step 7: Environment Variables Check
```bash
# Check compose environment
cd /path/to/compose/directory  # Locate compose.yaml
env | grep -E "(ROS_|SERIAL_|LIDAR_)" 
cat .env 2>/dev/null || echo "No .env file"

# Verify compose configuration
docker compose config 2>&1 | head -20
```

## Phase 1 Decision Matrix

### Scenario A: yolo_ros_cpu:local Image Missing
**Symptoms**: `docker images` shows no yolo_cpu image
**Next Action**: → **Phase 2A** (Image Transfer)
**Priority**: 🔴 Critical - No object detection possible
**AI Agent Command**: `ai_identify_issues` will detect and recommend Phase 2A

### Scenario B: Image Exists, Container Won't Start  
**Symptoms**: Image present, `docker logs yolo_ros` shows errors
**Next Action**: → **Phase 2B** (Container Debugging)
**Priority**: 🟠 High - Dependency/config issue
**AI Agent Command**: `ai_yolo_diagnosis` will identify container startup failures

### Scenario C: Container Running, No Topics
**Symptoms**: yolo_ros healthy, but no `/yolo/detections` topic
**Next Action**: → **Phase 3** (Integration Testing)
**Priority**: 🟡 Medium - Service connectivity issue
**AI Agent Command**: `ai_container_analysis` will show running containers with missing topics

### Scenario D: Topics Present, No Data Flow
**Symptoms**: Topics exist but no detection messages
**Next Action**: → **Phase 4** (Performance Tuning)
**Priority**: 🟢 Low - Optimization needed
**AI Agent Command**: Full diagnostic passes, proceed to integration testing

## Expected Diagnostic Outcomes

### Success Indicators ✅
- All 5 containers running
- Camera topics publishing at >5 Hz
- `/yolo/detections` topic exists and publishes
- System resources within limits (<75% RAM, <28GB storage)

### Failure Indicators ❌
- yolo_ros_cpu:local image not found
- numpy version conflicts in logs
- Camera topics not publishing
- Storage >30GB or RAM >80%

### Warning Indicators ⚠️
- Container restart loops
- Low detection rate (<1 Hz)
- High CPU usage (>90% sustained)
- Network connectivity issues between containers

## Diagnostic Report Template

```markdown
# Phase 1 Diagnostic Report - [Date]

## System Status
- **ROSBot Model**: [Output from uname -a]
- **Storage Usage**: [X GB / 32GB used]
- **Running Containers**: [List from docker ps]

## Container Analysis
- **microros**: [Status/Issues]
- **rosbot**: [Status/Issues]  
- **astra**: [Status/Issues]
- **rplidar**: [Status/Issues]
- **yolo_ros**: [Status/Issues - KEY FOCUS]

## ROS Topic Status
- **Camera Topics**: [Publishing rate, data flow]
- **YOLO Topics**: [Exist/Missing, publication status]
- **Network**: [Container connectivity]

## Resource Utilization
- **CPU Load**: [Current %]
- **Memory**: [Used/Available]
- **Docker Storage**: [Images size, container size]

## Identified Issues
1. [Primary Issue - Root cause analysis]
2. [Secondary Issues]
3. [Warning conditions]

## Recommended Next Phase
**Phase X**: [Specific next action based on findings]
**Priority**: [Critical/High/Medium/Low]
**ETA**: [Estimated time to resolution]
```

---
**Phase Status**: Ready for execution
**Prerequisites**: SSH access to ROSBot required
**Estimated Duration**: 15-30 minutes
**Next Phase**: Determined by diagnostic results