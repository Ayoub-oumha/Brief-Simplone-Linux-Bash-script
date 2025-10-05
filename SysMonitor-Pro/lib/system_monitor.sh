#!/bin/bash
# SysMonitor Pro - Module de surveillance système
# lib/system_monitor.sh

# === CHARGEMENT DES DÉPENDANCES ===
SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
source "$SCRIPT_DIR/logger.sh" 2>/dev/null || {
    echo "Erreur: Impossible de charger le système de logging" >&2
    exit 1
}

# === VARIABLES GLOBALES ===
declare -A SYSTEM_METRICS
declare -A ALERTS_TRIGGERED

# === SURVEILLANCE CPU ===

monitor_cpu_usage() {
    log_debug "Début surveillance CPU"
    
    local cpu_data
    local cpu_usage
    local load_avg
    local cpu_count
    
    # Méthode 1: Via /proc/stat (plus précise pour usage global)
    if [[ -r /proc/stat ]]; then
        # Lecture des données CPU à deux moments différents
        local cpu_line1=$(grep '^cpu ' /proc/stat)
        sleep 1
        local cpu_line2=$(grep '^cpu ' /proc/stat)
        
        # Extraction des valeurs (user, nice, system, idle, iowait, irq, softirq)
        read -a cpu_data1 <<< "$cpu_line1"
        read -a cpu_data2 <<< "$cpu_line2"
        
        # Calcul des deltas
        local user_delta=$((cpu_data2[1] - cpu_data1[1]))
        local nice_delta=$((cpu_data2[2] - cpu_data1[2]))
        local system_delta=$((cpu_data2[3] - cpu_data1[3]))
        local idle_delta=$((cpu_data2[4] - cpu_data1[4]))
        local iowait_delta=$((cpu_data2[5] - cpu_data1[5]))
        local irq_delta=$((cpu_data2[6] - cpu_data1[6]))
        local softirq_delta=$((cpu_data2[7] - cpu_data1[7]))
        
        # Calcul du total et usage
        local total_delta=$((user_delta + nice_delta + system_delta + idle_delta + iowait_delta + irq_delta + softirq_delta))
        local active_delta=$((total_delta - idle_delta))
        
        if [[ $total_delta -gt 0 ]]; then
            cpu_usage=$((active_delta * 100 / total_delta))
            SYSTEM_METRICS[cpu_user]=$((user_delta * 100 / total_delta))
            SYSTEM_METRICS[cpu_system]=$((system_delta * 100 / total_delta))
            SYSTEM_METRICS[cpu_iowait]=$((iowait_delta * 100 / total_delta))
        else
            cpu_usage=0
        fi
    else
        # Méthode alternative via 'top'
        cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | cut -d'%' -f1 | cut -d',' -f1)
        cpu_usage=${cpu_usage%.*}  # Suppression des décimales
    fi
    
    # Récupération du load average
    if [[ -r /proc/loadavg ]]; then
        read load_avg _ _ _ _ < /proc/loadavg
    else
        load_avg=$(uptime | awk -F'load average:' '{print $2}' | awk '{print $1}' | tr -d ',')
    fi
    
    # Nombre de CPU
    cpu_count=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo)
    
    # Stockage des métriques
    SYSTEM_METRICS[cpu_usage]=$cpu_usage
    SYSTEM_METRICS[load_average]=$load_avg
    SYSTEM_METRICS[cpu_count]=$cpu_count
    
    # Évaluation des seuils
    local status="OK"
    if [[ $cpu_usage -ge ${CPU_CRITICAL_THRESHOLD:-90} ]]; then
        status="CRITICAL"
        log_critical "CPU usage critical: ${cpu_usage}%"
        ALERTS_TRIGGERED[cpu_critical]=1
    elif [[ $cpu_usage -ge ${CPU_WARNING_THRESHOLD:-70} ]]; then
        status="WARNING"
        log_warning "CPU usage high: ${cpu_usage}%"
        ALERTS_TRIGGERED[cpu_warning]=1
    fi
    
    # Load average par rapport au nombre de CPU
    local load_per_cpu=$(echo "$load_avg $cpu_count" | awk '{printf "%.2f", $1/$2}')
    local load_critical_threshold=$(echo "$cpu_count ${LOAD_CRITICAL_MULTIPLIER:-2.0}" | awk '{print $1*$2}')
    local load_warning_threshold=$(echo "$cpu_count ${LOAD_WARNING_MULTIPLIER:-1.5}" | awk '{print $1*$2}')
    
    if (( $(echo "$load_avg > $load_critical_threshold" | bc -l 2>/dev/null || echo 0) )); then
        log_critical "Load average critical: $load_avg (${load_per_cpu}/CPU)"
        ALERTS_TRIGGERED[load_critical]=1
    elif (( $(echo "$load_avg > $load_warning_threshold" | bc -l 2>/dev/null || echo 0) )); then
        log_warning "Load average high: $load_avg (${load_per_cpu}/CPU)"
        ALERTS_TRIGGERED[load_warning]=1
    fi
    
    log_metric "CPU_Usage" "$cpu_usage" "%" "$status"
    log_metric "Load_Average" "$load_avg" "" "$status"
    
    log_debug "Surveillance CPU terminée: ${cpu_usage}% usage, load: $load_avg"
}

# === SURVEILLANCE MÉMOIRE ===

monitor_memory_usage() {
    log_debug "Début surveillance mémoire"
    
    local mem_total mem_free mem_available mem_buffers mem_cached
    local swap_total swap_free swap_used
    local memory_usage swap_usage
    
    if [[ -r /proc/meminfo ]]; then
        # Lecture des informations mémoire depuis /proc/meminfo
        mem_total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
        mem_free=$(awk '/^MemFree:/ {print $2}' /proc/meminfo)
        mem_available=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
        mem_buffers=$(awk '/^Buffers:/ {print $2}' /proc/meminfo)
        mem_cached=$(awk '/^Cached:/ {print $2}' /proc/meminfo)
        
        swap_total=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo)
        swap_free=$(awk '/^SwapFree:/ {print $2}' /proc/meminfo)
        
        # Calculs de l'utilisation mémoire
        local mem_used=$((mem_total - mem_available))
        memory_usage=$((mem_used * 100 / mem_total))
        
        # Calculs de l'utilisation swap
        if [[ $swap_total -gt 0 ]]; then
            swap_used=$((swap_total - swap_free))
            swap_usage=$((swap_used * 100 / swap_total))
        else
            swap_usage=0
        fi
        
        # Stockage des métriques (conversion KB vers MB)
        SYSTEM_METRICS[memory_total]=$((mem_total / 1024))
        SYSTEM_METRICS[memory_used]=$((mem_used / 1024))
        SYSTEM_METRICS[memory_free]=$((mem_available / 1024))
        SYSTEM_METRICS[memory_usage]=$memory_usage
        SYSTEM_METRICS[memory_buffers]=$((mem_buffers / 1024))
        SYSTEM_METRICS[memory_cached]=$((mem_cached / 1024))
        
        SYSTEM_METRICS[swap_total]=$((swap_total / 1024))
        SYSTEM_METRICS[swap_used]=$((swap_used / 1024))
        SYSTEM_METRICS[swap_free]=$((swap_free / 1024))
        SYSTEM_METRICS[swap_usage]=$swap_usage
        
    else
        # Méthode alternative via 'free'
        local free_output=$(free | grep '^Mem:')
        read _ mem_total mem_used mem_free _ _ mem_available <<< "$free_output"
        
        memory_usage=$((mem_used * 100 / mem_total))
        
        SYSTEM_METRICS[memory_total]=$((mem_total / 1024))
        SYSTEM_METRICS[memory_used]=$((mem_used / 1024))
        SYSTEM_METRICS[memory_usage]=$memory_usage
    fi
    
    # Évaluation des seuils mémoire
    local mem_status="OK"
    if [[ $memory_usage -ge ${MEMORY_CRITICAL_THRESHOLD:-95} ]]; then
        mem_status="CRITICAL"
        log_critical "Memory usage critical: ${memory_usage}%"
        ALERTS_TRIGGERED[memory_critical]=1
    elif [[ $memory_usage -ge ${MEMORY_WARNING_THRESHOLD:-80} ]]; then
        mem_status="WARNING"
        log_warning "Memory usage high: ${memory_usage}%"
        ALERTS_TRIGGERED[memory_warning]=1
    fi
    
    # Évaluation des seuils swap
    local swap_status="OK"
    if [[ $swap_usage -ge ${SWAP_CRITICAL_THRESHOLD:-80} ]]; then
        swap_status="CRITICAL"
        log_critical "Swap usage critical: ${swap_usage}%"
        ALERTS_TRIGGERED[swap_critical]=1
    elif [[ $swap_usage -ge ${SWAP_WARNING_THRESHOLD:-50} ]]; then
        swap_status="WARNING"
        log_warning "Swap usage high: ${swap_usage}%"
        ALERTS_TRIGGERED[swap_warning]=1
    fi
    
    log_metric "Memory_Usage" "$memory_usage" "%" "$mem_status"
    log_metric "Swap_Usage" "$swap_usage" "%" "$swap_status"
    
    log_debug "Surveillance mémoire terminée: ${memory_usage}% RAM, ${swap_usage}% SWAP"
}

# === SURVEILLANCE DISQUE ===

monitor_disk_space() {
    log_debug "Début surveillance espace disque"
    
    local partition usage_percent mount_point
    local critical_found=false
    local warning_found=false
    
    # Surveillance des partitions critiques
    for partition in "${CRITICAL_PARTITIONS[@]:-"/" "/var" "/tmp" "/home"}"; do
        if mountpoint -q "$partition" 2>/dev/null || [[ "$partition" == "/" ]]; then
            # Utilisation de df pour obtenir l'utilisation du disque
            local df_output=$(df -h "$partition" 2>/dev/null | tail -n 1)
            
            if [[ -n "$df_output" ]]; then
                read _ _ _ _ usage_percent mount_point <<< "$df_output"
                usage_percent=${usage_percent%\%}  # Suppression du symbole %
                
                # Stockage des métriques
                SYSTEM_METRICS["disk_usage_${partition//\//_}"]=$usage_percent
                
                # Évaluation des seuils
                local status="OK"
                if [[ $usage_percent -ge ${DISK_CRITICAL_THRESHOLD:-95} ]]; then
                    status="CRITICAL"
                    log_critical "Disk space critical on $partition: ${usage_percent}%"
                    ALERTS_TRIGGERED["disk_critical_${partition//\//_}"]=1
                    critical_found=true
                elif [[ $usage_percent -ge ${DISK_WARNING_THRESHOLD:-80} ]]; then
                    status="WARNING"
                    log_warning "Disk space high on $partition: ${usage_percent}%"
                    ALERTS_TRIGGERED["disk_warning_${partition//\//_}"]=1
                    warning_found=true
                fi
                
                log_metric "Disk_Usage_${partition//\//_}" "$usage_percent" "%" "$status"
                
                # Vérification de l'utilisation des inodes
                check_inode_usage "$partition"
            fi
        else
            log_warning "Partition $partition not mounted or not accessible"
        fi
    done
    
    # Surveillance globale de tous les systèmes de fichiers
    while read -r filesystem size used avail use_percent mount; do
        [[ "$filesystem" =~ ^/dev/ ]] || continue
        [[ "$mount" =~ ^/(proc|sys|dev|run|tmp) ]] && continue
        
        local usage=${use_percent%\%}
        SYSTEM_METRICS["disk_usage_${mount//\//_}"]=$usage
        
        if [[ $usage -ge ${DISK_CRITICAL_THRESHOLD:-95} ]]; then
            log_critical "Disk space critical on $mount: ${usage}%"
            critical_found=true
        elif [[ $usage -ge ${DISK_WARNING_THRESHOLD:-80} ]]; then
            log_warning "Disk space high on $mount: ${usage}%"
            warning_found=true
        fi
    done < <(df -h | tail -n +2)
    
    # Statut global du disque
    local global_status="OK"
    if $critical_found; then
        global_status="CRITICAL"
    elif $warning_found; then
        global_status="WARNING"
    fi
    
    log_debug "Surveillance disque terminée, statut global: $global_status"
}

# === SURVEILLANCE UTILISATION INODES ===

check_inode_usage() {
    local partition="$1"
    
    local inode_output=$(df -i "$partition" 2>/dev/null | tail -n 1)
    if [[ -n "$inode_output" ]]; then
        read _ inodes_total inodes_used inodes_free inode_percent _ <<< "$inode_output"
        inode_percent=${inode_percent%\%}
        
        SYSTEM_METRICS["inode_usage_${partition//\//_}"]=$inode_percent
        
        if [[ $inode_percent -ge ${INODE_CRITICAL_THRESHOLD:-95} ]]; then
            log_critical "Inode usage critical on $partition: ${inode_percent}%"
            ALERTS_TRIGGERED["inode_critical_${partition//\//_}"]=1
        elif [[ $inode_percent -ge ${INODE_WARNING_THRESHOLD:-80} ]]; then
            log_warning "Inode usage high on $partition: ${inode_percent}%"
            ALERTS_TRIGGERED["inode_warning_${partition//\//_}"]=1
        fi
        
        log_metric "Inode_Usage_${partition//\//_}" "$inode_percent" "%" "OK"
    fi
}

# === SURVEILLANCE CHARGE SYSTÈME ===

monitor_system_load() {
    log_debug "Début surveillance charge système"
    
    local process_count running_processes zombie_processes
    local users_logged_in uptime_seconds
    
    # Nombre total de processus
    if [[ -r /proc/loadavg ]]; then
        read _ _ _ running_total _ < /proc/loadavg
        running_processes=${running_total%/*}
        process_count=${running_total#*/}
    else
        process_count=$(ps aux --no-headers | wc -l)
        running_processes=$(ps aux --no-headers | awk '$8 ~ /^[RD]/ {count++} END {print count+0}')
    fi
    
    # Processus zombies
    zombie_processes=$(ps aux --no-headers | awk '$8 ~ /^Z/ {count++} END {print count+0}')
    
    # Utilisateurs connectés
    users_logged_in=$(who | wc -l)
    
    # Uptime du système
    if [[ -r /proc/uptime ]]; then
        read uptime_seconds _ < /proc/uptime
        uptime_seconds=${uptime_seconds%.*}
    else
        uptime_seconds=$(cut -d' ' -f1 /proc/uptime 2>/dev/null || echo 0)
    fi
    
    # Stockage des métriques
    SYSTEM_METRICS[process_count]=$process_count
    SYSTEM_METRICS[running_processes]=$running_processes
    SYSTEM_METRICS[zombie_processes]=$zombie_processes
    SYSTEM_METRICS[users_logged_in]=$users_logged_in
    SYSTEM_METRICS[uptime_seconds]=$uptime_seconds
    
    # Conversion uptime en format lisible
    local uptime_days=$((uptime_seconds / 86400))
    local uptime_hours=$(((uptime_seconds % 86400) / 3600))
    local uptime_minutes=$(((uptime_seconds % 3600) / 60))
    SYSTEM_METRICS[uptime_formatted]="${uptime_days}d ${uptime_hours}h ${uptime_minutes}m"
    
    # Évaluation des seuils
    local status="OK"
    if [[ $process_count -ge ${PROCESS_COUNT_CRITICAL:-300} ]]; then
        status="CRITICAL"
        log_critical "Process count critical: $process_count"
        ALERTS_TRIGGERED[process_count_critical]=1
    elif [[ $process_count -ge ${PROCESS_COUNT_WARNING:-200} ]]; then
        status="WARNING"
        log_warning "Process count high: $process_count"
        ALERTS_TRIGGERED[process_count_warning]=1
    fi
    
    # Alerte sur les processus zombies
    if [[ $zombie_processes -gt 0 ]]; then
        log_warning "Zombie processes detected: $zombie_processes"
        ALERTS_TRIGGERED[zombie_processes]=1
    fi
    
    log_metric "Process_Count" "$process_count" "" "$status"
    log_metric "Running_Processes" "$running_processes" "" "OK"
    log_metric "Zombie_Processes" "$zombie_processes" "" "$([[ $zombie_processes -gt 0 ]] && echo "WARNING" || echo "OK")"
    log_metric "Users_Logged_In" "$users_logged_in" "" "OK"
    
    log_debug "Surveillance charge système terminée: $process_count processus, $zombie_processes zombies"
}

# === SURVEILLANCE TEMPÉRATURE (SI DISPONIBLE) ===

monitor_temperature() {
    log_debug "Début surveillance température"
    
    local temp_found=false
    local temp_sensors=()
    
    # Recherche des capteurs de température
    if command -v sensors >/dev/null 2>&1; then
        # Utilisation de lm-sensors
        while IFS= read -r line; do
            if [[ $line =~ Core\ [0-9]+:.*\+([0-9]+\.[0-9]+)°C ]]; then
                local temp=${BASH_REMATCH[1]%.*}
                temp_sensors+=("$temp")
                temp_found=true
            fi
        done < <(sensors 2>/dev/null)
    fi
    
    # Alternative via /sys/class/thermal
    if ! $temp_found && [[ -d /sys/class/thermal ]]; then
        for thermal_zone in /sys/class/thermal/thermal_zone*/temp; do
            if [[ -r "$thermal_zone" ]]; then
                local temp_millidegrees=$(<"$thermal_zone")
                local temp=$((temp_millidegrees / 1000))
                temp_sensors+=("$temp")
                temp_found=true
            fi
        done
    fi
    
    if $temp_found && [[ ${#temp_sensors[@]} -gt 0 ]]; then
        # Calcul de la température moyenne
        local temp_sum=0
        local temp_max=0
        
        for temp in "${temp_sensors[@]}"; do
            temp_sum=$((temp_sum + temp))
            [[ $temp -gt $temp_max ]] && temp_max=$temp
        done
        
        local temp_avg=$((temp_sum / ${#temp_sensors[@]}))
        
        SYSTEM_METRICS[temperature_avg]=$temp_avg
        SYSTEM_METRICS[temperature_max]=$temp_max
        
        # Évaluation des seuils
        local status="OK"
        if [[ $temp_max -ge ${TEMP_CRITICAL_THRESHOLD:-85} ]]; then
            status="CRITICAL"
            log_critical "Temperature critical: ${temp_max}°C"
            ALERTS_TRIGGERED[temperature_critical]=1
        elif [[ $temp_max -ge ${TEMP_WARNING_THRESHOLD:-70} ]]; then
            status="WARNING"
            log_warning "Temperature high: ${temp_max}°C"
            ALERTS_TRIGGERED[temperature_warning]=1
        fi
        
        log_metric "Temperature_Max" "$temp_max" "°C" "$status"
        log_metric "Temperature_Avg" "$temp_avg" "°C" "OK"
        
        log_debug "Surveillance température terminée: max ${temp_max}°C, avg ${temp_avg}°C"
    else
        log_debug "Aucun capteur de température disponible"
    fi
}

# === FONCTION PRINCIPALE DE SURVEILLANCE SYSTÈME ===

run_system_monitoring() {
    log_info "Début du monitoring système"
    
    local start_time=$(date +%s.%N)
    
    # Réinitialisation des alertes
    ALERTS_TRIGGERED=()
    
    # Exécution des modules de surveillance
    monitor_cpu_usage
    monitor_memory_usage
    monitor_disk_space
    monitor_system_load
    monitor_temperature
    
    # Calcul du temps d'exécution
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc -l 2>/dev/null || echo "0")
    local duration_ms=$(echo "$duration * 1000" | bc -l 2>/dev/null || echo "0")
    
    log_performance "System_Monitoring" "${duration_ms%.*}" "ms"
    
    # Résumé des alertes
    local alert_count=${#ALERTS_TRIGGERED[@]}
    if [[ $alert_count -gt 0 ]]; then
        log_warning "System monitoring completed with $alert_count alerts"
        for alert in "${!ALERTS_TRIGGERED[@]}"; do
            log_debug "Alert triggered: $alert"
        done
    else
        log_success "System monitoring completed successfully - all metrics normal"
    fi
    
    return $alert_count
}

# === FONCTIONS D'ACCÈS AUX MÉTRIQUES ===

get_metric() {
    local metric_name="$1"
    echo "${SYSTEM_METRICS[$metric_name]:-0}"
}

get_all_metrics() {
    for metric in "${!SYSTEM_METRICS[@]}"; do
        echo "$metric=${SYSTEM_METRICS[$metric]}"
    done
}

get_alerts() {
    for alert in "${!ALERTS_TRIGGERED[@]}"; do
        echo "$alert"
    done
}

# === INITIALISATION ===

# Chargement de la configuration si pas déjà fait
if [[ -z "${CPU_WARNING_THRESHOLD:-}" ]]; then
    local config_dir="$(dirname "$SCRIPT_DIR")/config"
    [[ -f "$config_dir/settings.conf" ]] && source "$config_dir/settings.conf"
    [[ -f "$config_dir/thresholds.conf" ]] && source "$config_dir/thresholds.conf"
fi

log_debug "Module system_monitor.sh chargé"