# ROSBot YOLO Deployment - Project Planning & Remediation

## Project Overview

**Objective**: Deploy functional object detection system on ROSBot 2 PRO with severe resource constraints (32GB storage) using CPU-only YOLO processing.

**Current Status**: CRITICAL - yolo_ros service not running, missing from active container stack

**Key Constraints**:
- 32GB total storage (need to keep <28GB used)
- ARM CPU only (no GPU acceleration)
- Legacy Husarion container dependencies
- Numpy version conflicts between containers

## Architecture Overview

### Target Container Stack
```
┌─ ROSBot Hardware Layer ─┐
│ husarion/micro-ros-agent │ ← Serial hardware bridge
│ husarion/rosbot          │ ← Robot control/sensors  
└─────────────────────────┘
           ↕
┌─ Perception Layer ──────┐
│ husarion/astra          │ ← Camera: /camera/color/image_raw
│ husarion/rplidar        │ ← LIDAR data
└─────────────────────────┘
           ↕
┌─ Processing Layer ──────┐
│ yolo_ros_cpu:local      │ ← Object detection (CPU-only)
└─────────────────────────┘
           ↓
    /yolo/detections
```

### Critical Dependencies
- **Image Flow**: Astra camera → yolo_cpu container
- **Topic**: `/camera/color/image_raw` (bgr8 encoding)
- **Network**: All containers on `husarion_ws_default` network
- **RMW**: FastRTPS for inter-container communication

## Problem Analysis

### Identified Issues

#### 1. **CRITICAL: Missing yolo_ros Container** 
- **Symptom**: effective-compose.yaml shows only 4/5 services running
- **Root Cause**: yolo_ros_cpu:local image not available on robot
- **Impact**: Zero object detection functionality

#### 2. **Container Image Deployment Gap**
- **Issue**: Custom yolo_cpu image built locally, not transferred to robot
- **Evidence**: compose.yaml references non-existent local image
- **Solution**: Image transfer or remote build required

#### 3. **Dependency Version Conflicts**
- **Conflict**: Husarion containers (18+ months old) vs yolo_cpu (current deps)
- **Risk**: numpy/cv_bridge ABI incompatibility
- **Mitigation**: Pinned numpy==1.26.4 in yolo_cpu

#### 4. **Resource Consumption Risk**
- **Container Sizes**: 
  - husarion/astra: 1.66GB
  - husarion/rosbot: 1.16GB
  - yolo_ros_cpu: ~3GB
  - Total: >6GB containers on 32GB system
- **Runtime Memory**: Estimated 2-4GB RAM usage under load

#### 5. **Hardware Device Mapping**
- **Inconsistency**: Environment variables vs effective configuration
- **Serial Ports**: /dev/ttyS4 (microros) vs /dev/ttyUSB0 (rplidar)
- **USB Camera**: Privileged access required for Astra

## Success Criteria

### Functional Requirements
- [ ] yolo_ros container starts and stays healthy
- [ ] `/yolo/detections` topic publishes detection results
- [ ] Detection rate: >1 Hz for basic object classes
- [ ] Camera integration: Subscribe to `/camera/color/image_raw`
- [ ] Model performance: yolov8n.pt running on CPU

### Performance Requirements  
- [ ] Total container memory usage <75% system RAM
- [ ] Storage usage <28GB (4GB buffer for logs/temp)
- [ ] Detection latency <2 seconds per frame
- [ ] System uptime >24h without crashes

### Integration Requirements
- [ ] All 5 containers running simultaneously
- [ ] ROS topic connectivity between all services
- [ ] No numpy/OpenCV version conflicts
- [ ] Hardware device access (camera, serial ports)

## Risk Assessment

### High Risk Items
1. **Storage Exhaustion**: 32GB limit with 6GB+ containers
2. **Dependency Conflicts**: Numpy version mismatches causing cv_bridge failures
3. **ARM CPU Performance**: Insufficient processing power for real-time detection
4. **Container Startup Dependencies**: Timing issues between astra and yolo_ros

### Medium Risk Items  
1. **Network Configuration**: RMW implementation mismatches
2. **Device Permissions**: USB/serial access in containers
3. **Image Format Compatibility**: Astra output vs YOLO input expectations

### Mitigation Strategies
- **Storage**: Use docker image transfer, not local builds
- **Dependencies**: Translation node for format conversion
- **Performance**: Smallest model (yolov8n.pt), reduced resolution
- **Fallback**: Remote processing on development machine

## Next Actions Required

### Phase 1: Immediate Diagnostic ⚠️ **URGENT**
**Requires SSH access to robot**

### Phase 2: Image Deployment Fix
**Deploy yolo_ros_cpu:local to robot**

### Phase 3: Integration Testing  
**Validate container connectivity and topics**

### Phase 4: Performance Optimization
**Tune for ARM CPU constraints**

### Phase 5: Fallback Implementation
**Remote processing if local fails**

---
**Document Status**: Initial analysis complete
**Next Update**: After Phase 1 diagnostic results  
**Owner**: Development team
**Last Updated**: September 24, 2025