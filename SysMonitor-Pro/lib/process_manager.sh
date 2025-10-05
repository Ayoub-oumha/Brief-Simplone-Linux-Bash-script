#!/bin/bash
# SysMonitor Pro - Module de gestion des processus
# lib/process_manager.sh

# === CHARGEMENT DES DÉPENDANCES ===
SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
source "$SCRIPT_DIR/logger.sh" 2>/dev/null || {
    echo "Erreur: Impossible de charger le système de logging" >&2
    exit 1
}

# === VARIABLES GLOBALES ===
declare -A PROCESS_METRICS
declare -A TOP_PROCESSES
declare -A PROBLEMATIC_PROCESSES
declare -a ZOMBIE_PROCESSES
declare -a MONITORED_PROCESSES

# === LISTE DES TOP PROCESSUS ===

list_top_processes() {
    log_debug "Début analyse des top processus"
    
    local sort_by="${1:-cpu}"  # cpu, memory, both
    local count="${TOP_PROCESSES_COUNT:-10}"
    
    # Réinitialisation
    TOP_PROCESSES=()
    
    case "$sort_by" in
        "cpu")
            # Top processus par utilisation CPU
            while IFS= read -r line; do
                local pid user cpu mem vsz rss tty stat start time command
                read pid user cpu mem vsz rss tty stat start time command <<< "$line"
                
                # Filtrage des processus système non pertinents
                [[ "$command" =~ ^\[.*\]$ ]] && continue
                [[ "$cpu" == "0.0" ]] && continue
                
                TOP_PROCESSES["cpu_${pid}"]="$pid|$user|$cpu|$mem|$command"
                
                # Alerte si processus très consommateur
                local cpu_int=${cpu%.*}
                if [[ $cpu_int -ge ${PROCESS_CPU_THRESHOLD:-20} ]]; then
                    log_warning "High CPU process detected: $command (PID: $pid, CPU: $cpu%)"
                    PROBLEMATIC_PROCESSES["high_cpu_$pid"]="$pid|$command|CPU|$cpu%"
                fi
                
            done < <(ps aux --no-headers --sort=-%cpu | head -n "$count")
            ;;
            
        "memory")
            # Top processus par utilisation mémoire
            while IFS= read -r line; do
                local pid user cpu mem vsz rss tty stat start time command
                read pid user cpu mem vsz rss tty stat start time command <<< "$line"
                
                [[ "$command" =~ ^\[.*\]$ ]] && continue
                [[ "$mem" == "0.0" ]] && continue
                
                TOP_PROCESSES["mem_${pid}"]="$pid|$user|$cpu|$mem|$command"
                
                # Alerte si processus très consommateur
                local mem_int=${mem%.*}
                if [[ $mem_int -ge ${PROCESS_MEMORY_THRESHOLD:-10} ]]; then
                    log_warning "High memory process detected: $command (PID: $pid, MEM: $mem%)"
                    PROBLEMATIC_PROCESSES["high_mem_$pid"]="$pid|$command|MEM|$mem%"
                fi
                
            done < <(ps aux --no-headers --sort=-%mem | head -n "$count")
            ;;
            
        "both")
            # Analyse combinée CPU + Mémoire
            list_top_processes "cpu"
            list_top_processes "memory"
            ;;
    esac
    
    # Comptage des processus par utilisateur
    local user_process_count
    declare -A user_processes
    
    while IFS= read -r user count; do
        user_processes["$user"]="$count"
        if [[ $count -gt 50 ]]; then  # Seuil arbitraire
            log_warning "User $user has many processes: $count"
        fi
    done < <(ps aux --no-headers | awk '{print $1}' | sort | uniq -c | sort -nr)
    
    PROCESS_METRICS[top_processes_analyzed]=${#TOP_PROCESSES[@]}
    
    log_debug "Analyse top processus terminée: ${#TOP_PROCESSES[@]} processus analysés"
}

# === DÉTECTION DES PROCESSUS ZOMBIES ===

find_zombie_processes() {
    log_debug "Début détection processus zombies"
    
    ZOMBIE_PROCESSES=()
    local zombie_count=0
    
    # Méthode 1: via /proc/*/stat
    if [[ -d /proc ]]; then
        for proc_dir in /proc/[0-9]*; do
            [[ -r "$proc_dir/stat" ]] || continue
            
            local stat_line
            read -r stat_line < "$proc_dir/stat" 2>/dev/null || continue
            
            # Le 3ème champ indique l'état du processus
            local fields=($stat_line)
            local state="${fields[2]}"
            
            if [[ "$state" == "Z" ]]; then
                local pid="${fields[0]}"
                local comm="${fields[1]}"
                comm=${comm#(}  # Suppression de la parenthèse ouvrante
                comm=${comm%)}  # Suppression de la parenthèse fermante
                
                ZOMBIE_PROCESSES+=("$pid|$comm")
                ((zombie_count++))
                
                log_warning "Zombie process detected: $comm (PID: $pid)"
                
                # Tentative d'identification du processus parent
                local ppid="${fields[3]}"
                if [[ -r "/proc/$ppid/comm" ]]; then
                    local parent_name
                    read -r parent_name < "/proc/$ppid/comm" 2>/dev/null
                    log_debug "Zombie parent process: $parent_name (PPID: $ppid)"
                fi
            fi
        done
    fi
    
    # Méthode alternative via ps
    if [[ $zombie_count -eq 0 ]]; then
        while IFS= read -r line; do
            local pid user cpu mem vsz rss tty stat start time command
            read pid user cpu mem vsz rss tty stat start time command <<< "$line"
            
            if [[ "$stat" =~ ^.*Z.* ]]; then
                ZOMBIE_PROCESSES+=("$pid|$command")
                ((zombie_count++))
                log_warning "Zombie process detected via ps: $command (PID: $pid)"
            fi
        done < <(ps aux --no-headers | grep " Z ")
    fi
    
    PROCESS_METRICS[zombie_count]=$zombie_count
    
    if [[ $zombie_count -gt 0 ]]; then
        log_error "Found $zombie_count zombie processes"
        return 1
    else
        log_debug "No zombie processes found"
        return 0
    fi
}

# === SURVEILLANCE DE PROCESSUS SPÉCIFIQUES ===

monitor_specific_process() {
    local process_identifier="$1"  # PID, nom du processus, ou pattern
    local monitoring_type="${2:-name}"  # pid, name, pattern
    
    log_debug "Surveillance processus spécifique: $process_identifier ($monitoring_type)"
    
    local pids=()
    local found=false
    
    case "$monitoring_type" in
        "pid")
            if [[ -d "/proc/$process_identifier" ]]; then
                pids=("$process_identifier")
                found=true
            fi
            ;;
            
        "name")
            while IFS= read -r pid; do
                [[ -n "$pid" ]] && pids+=("$pid") && found=true
            done < <(pgrep -f "$process_identifier" 2>/dev/null)
            ;;
            
        "pattern")
            while IFS= read -r pid command; do
                if [[ "$command" =~ $process_identifier ]]; then
                    pids+=("$pid")
                    found=true
                fi
            done < <(ps aux --no-headers | awk '{print $2, $11}')
            ;;
    esac
    
    if ! $found; then
        log_warning "Process not found: $process_identifier"
        return 1
    fi
    
    # Surveillance de chaque PID trouvé
    for pid in "${pids[@]}"; do
        monitor_single_process "$pid"
    done
    
    return 0
}

monitor_single_process() {
    local pid="$1"
    
    # Vérification que le processus existe toujours
    [[ -d "/proc/$pid" ]] || {
        log_warning "Process PID $pid no longer exists"
        return 1
    }
    
    local process_info
    declare -A proc_data
    
    # Lecture des informations depuis /proc
    if [[ -r "/proc/$pid/stat" ]]; then
        local stat_line
        read -r stat_line < "/proc/$pid/stat"
        local fields=($stat_line)
        
        proc_data[pid]="${fields[0]}"
        proc_data[comm]="${fields[1]}"
        proc_data[state]="${fields[2]}"
        proc_data[ppid]="${fields[3]}"
        proc_data[utime]="${fields[13]}"
        proc_data[stime]="${fields[14]}"
        proc_data[vsize]="${fields[22]}"
        proc_data[rss]="${fields[23]}"
    fi
    
    # Lecture des informations depuis /proc/pid/status
    if [[ -r "/proc/$pid/status" ]]; then
        while IFS=$'\t' read -r key value; do
            case "$key" in
                "Name:") proc_data[name]="$value" ;;
                "State:") proc_data[detailed_state]="$value" ;;
                "Uid:") proc_data[uid]="$value" ;;
                "VmSize:") proc_data[vmsize]="${value% kB}" ;;
                "VmRSS:") proc_data[vmrss]="${value% kB}" ;;
                "Threads:") proc_data[threads]="$value" ;;
            esac
        done < "/proc/$pid/status"
    fi
    
    # Ligne de commande complète
    if [[ -r "/proc/$pid/cmdline" ]]; then
        proc_data[cmdline]=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
    fi
    
    # Calcul d'utilisation des ressources via ps
    local ps_info=$(ps -p "$pid" -o pid,user,%cpu,%mem,vsz,rss,stat,start,time,comm --no-headers 2>/dev/null)
    if [[ -n "$ps_info" ]]; then
        read -r ps_pid ps_user ps_cpu ps_mem ps_vsz ps_rss ps_stat ps_start ps_time ps_comm <<< "$ps_info"
        proc_data[cpu_percent]="$ps_cpu"
        proc_data[mem_percent]="$ps_mem"
        proc_data[user]="$ps_user"
    fi
    
    # Stockage des informations
    MONITORED_PROCESSES+=("$pid|${proc_data[name]:-unknown}|${proc_data[cpu_percent]:-0}|${proc_data[mem_percent]:-0}|${proc_data[state]:-?}")
    
    # Évaluation des seuils
    local cpu_val=${proc_data[cpu_percent]%.*}
    local mem_val=${proc_data[mem_percent]%.*}
    
    if [[ $cpu_val -ge ${PROCESS_CPU_THRESHOLD:-20} ]]; then
        log_warning "Process $pid (${proc_data[name]}) high CPU: ${proc_data[cpu_percent]}%"
        PROBLEMATIC_PROCESSES["monitored_cpu_$pid"]="$pid|${proc_data[name]}|CPU|${proc_data[cpu_percent]}%"
    fi
    
    if [[ $mem_val -ge ${PROCESS_MEMORY_THRESHOLD:-10} ]]; then
        log_warning "Process $pid (${proc_data[name]}) high memory: ${proc_data[mem_percent]}%"
        PROBLEMATIC_PROCESSES["monitored_mem_$pid"]="$pid|${proc_data[name]}|MEM|${proc_data[mem_percent]}%"
    fi
    
    log_debug "Process $pid monitored: CPU=${proc_data[cpu_percent]}%, MEM=${proc_data[mem_percent]}%"
}

# === GESTION DES PROCESSUS PROBLÉMATIQUES ===

kill_problematic_process() {
    local pid="$1"
    local signal="${2:-TERM}"
    local force_after="${3:-10}"  # Secondes avant SIGKILL
    
    log_debug "Tentative d'arrêt du processus $pid avec signal $signal"
    
    # Vérification que le processus existe
    if ! kill -0 "$pid" 2>/dev/null; then
        log_warning "Process $pid does not exist or cannot be signaled"
        return 1
    fi
    
    # Récupération d'informations sur le processus avant arrêt
    local process_name="unknown"
    if [[ -r "/proc/$pid/comm" ]]; then
        read -r process_name < "/proc/$pid/comm" 2>/dev/null
    fi
    
    local process_cmdline="unknown"
    if [[ -r "/proc/$pid/cmdline" ]]; then
        process_cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
    fi
    
    log_info "Stopping process: $process_name (PID: $pid, CMD: $process_cmdline)"
    
    # Envoi du signal initial
    if kill -"$signal" "$pid" 2>/dev/null; then
        log_debug "Signal $signal sent to process $pid"
        
        # Attente que le processus se termine
        local waited=0
        while [[ $waited -lt $force_after ]] && kill -0 "$pid" 2>/dev/null; do
            sleep 1
            ((waited++))
        done
        
        # Vérification si le processus est toujours vivant
        if kill -0 "$pid" 2>/dev/null; then
            log_warning "Process $pid did not terminate after $force_after seconds, using SIGKILL"
            
            if kill -KILL "$pid" 2>/dev/null; then
                log_warning "Process $pid forcefully killed with SIGKILL"
                sleep 2
                
                # Vérification finale
                if kill -0 "$pid" 2>/dev/null; then
                    log_error "Failed to kill process $pid even with SIGKILL"
                    return 1
                else
                    log_success "Process $pid successfully killed"
                    return 0
                fi
            else
                log_error "Failed to send SIGKILL to process $pid"
                return 1
            fi
        else
            log_success "Process $pid terminated gracefully"
            return 0
        fi
    else
        log_error "Failed to send signal $signal to process $pid"
        return 1
    fi
}

# === SURVEILLANCE DES PROCESSUS SUSPECTS ===

detect_suspicious_processes() {
    log_debug "Début détection de processus suspects"
    
    local suspicious_count=0
    declare -a suspicious_patterns=(
        ".*\.tmp$"          # Fichiers temporaires suspects
        "^[a-z]{1,3}$"      # Noms très courts
        "^[0-9]+$"          # Noms numériques uniquement
        ".*[Mm]iner.*"      # Possible crypto-mining
        ".*[Bb]ot.*"        # Possible botnet
        ".*[Dd]ownload.*"   # Téléchargements suspects
    )
    
    # Analyse des processus en cours
    while IFS= read -r line; do
        local pid user cpu mem vsz rss tty stat start time command
        read pid user cpu mem vsz rss tty stat start time command <<< "$line"
        
        # Vérification des patterns suspects
        for pattern in "${suspicious_patterns[@]}"; do
            if [[ "$command" =~ $pattern ]]; then
                log_warning "Suspicious process pattern detected: $command (PID: $pid)"
                PROBLEMATIC_PROCESSES["suspicious_$pid"]="$pid|$command|SUSPICIOUS|$pattern"
                ((suspicious_count++))
                break
            fi
        done
        
        # Processus avec utilisation CPU très élevée de manière suspecte
        local cpu_int=${cpu%.*}
        if [[ $cpu_int -ge ${SUSPICIOUS_PROCESS_CPU:-95} ]]; then
            # Vérification que ce n'est pas un processus système légitime
            if [[ ! "$command" =~ ^(kernel|kthread|migration|rcu_|watchdog) ]]; then
                log_critical "Potentially malicious high-CPU process: $command (PID: $pid, CPU: $cpu%)"
                PROBLEMATIC_PROCESSES["malicious_cpu_$pid"]="$pid|$command|MALICIOUS_CPU|$cpu%"
                ((suspicious_count++))
            fi
        fi
        
        # Processus tournant depuis des répertoires temporaires
        if [[ -r "/proc/$pid/cwd" ]]; then
            local cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null)
            if [[ "$cwd" =~ ^(/tmp|/var/tmp|/dev/shm) ]]; then
                log_warning "Process running from temporary directory: $command (PID: $pid, CWD: $cwd)"
                PROBLEMATIC_PROCESSES["temp_dir_$pid"]="$pid|$command|TEMP_DIR|$cwd"
                ((suspicious_count++))
            fi
        fi
        
    done < <(ps aux --no-headers)
    
    PROCESS_METRICS[suspicious_processes]=$suspicious_count
    
    if [[ $suspicious_count -gt 0 ]]; then
        log_warning "Detected $suspicious_count suspicious processes"
        return 1
    else
        log_debug "No suspicious processes detected"
        return 0
    fi
}

# === ANALYSE DES CONNEXIONS RÉSEAU DES PROCESSUS ===

analyze_process_network_connections() {
    log_debug "Analyse des connexions réseau des processus"
    
    local connection_count=0
    declare -A process_connections
    
    # Utilisation de netstat ou ss pour analyser les connexions
    if command -v ss >/dev/null 2>&1; then
        # Méthode moderne avec ss
        while IFS= read -r line; do
            [[ "$line" =~ users:\(\(\"(.+)\",pid=([0-9]+) ]] || continue
            
            local process_name="${BASH_REMATCH[1]}"
            local pid="${BASH_REMATCH[2]}"
            
            process_connections["$pid"]="${process_connections["$pid"]:-0}"
            ((process_connections["$pid"]++))
            ((connection_count++))
            
        done < <(ss -tulpn 2>/dev/null)
        
    elif command -v netstat >/dev/null 2>&1; then
        # Méthode classique avec netstat
        while IFS= read -r proto recv send local foreign state pid_program; do
            [[ "$pid_program" =~ ^([0-9]+)/(.+)$ ]] || continue
            
            local pid="${BASH_REMATCH[1]}"
            local program="${BASH_REMATCH[2]}"
            
            process_connections["$pid"]="${process_connections["$pid"]:-0}"
            ((process_connections["$pid"]++))
            ((connection_count++))
            
        done < <(netstat -tulpn 2>/dev/null | grep -v "^Active")
    fi
    
    # Détection de processus avec trop de connexions
    for pid in "${!process_connections[@]}"; do
        local conn_count="${process_connections[$pid]}"
        
        if [[ $conn_count -gt 100 ]]; then  # Seuil arbitraire
            local process_name="unknown"
            [[ -r "/proc/$pid/comm" ]] && read -r process_name < "/proc/$pid/comm" 2>/dev/null
            
            log_warning "Process with many network connections: $process_name (PID: $pid, Connections: $conn_count)"
            PROBLEMATIC_PROCESSES["high_conn_$pid"]="$pid|$process_name|HIGH_CONN|$conn_count"
        fi
    done
    
    PROCESS_METRICS[total_network_connections]=$connection_count
    PROCESS_METRICS[processes_with_connections]=${#process_connections[@]}
    
    log_debug "Analyse connexions terminée: $connection_count connexions, ${#process_connections[@]} processus"
}

# === FONCTION PRINCIPALE DE GESTION DES PROCESSUS ===

run_process_monitoring() {
    log_info "Début du monitoring des processus"
    
    local start_time=$(date +%s.%N)
    
    # Réinitialisation des données
    PROCESS_METRICS=()
    TOP_PROCESSES=()
    PROBLEMATIC_PROCESSES=()
    ZOMBIE_PROCESSES=()
    MONITORED_PROCESSES=()
    
    # Exécution des modules d'analyse
    list_top_processes "both"
    find_zombie_processes
    detect_suspicious_processes
    analyze_process_network_connections
    
    # Surveillance de processus critiques configurés
    if [[ -n "${CRITICAL_PROCESSES:-}" ]]; then
        for process in "${CRITICAL_PROCESSES[@]}"; do
            monitor_specific_process "$process" "name"
        done
    fi
    
    # Calcul du temps d'exécution
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc -l 2>/dev/null || echo "0")
    local duration_ms=$(echo "$duration * 1000" | bc -l 2>/dev/null || echo "0")
    
    log_performance "Process_Monitoring" "${duration_ms%.*}" "ms"
    
    # Résumé des résultats
    local total_issues=${#PROBLEMATIC_PROCESSES[@]}
    local zombie_count=${#ZOMBIE_PROCESSES[@]}
    
    if [[ $total_issues -gt 0 ]] || [[ $zombie_count -gt 0 ]]; then
        log_warning "Process monitoring completed with issues: $total_issues problematic processes, $zombie_count zombies"
        return 1
    else
        log_success "Process monitoring completed successfully - no issues detected"
        return 0
    fi
}

# === FONCTIONS D'ACCÈS AUX DONNÉES ===

get_process_metric() {
    local metric_name="$1"
    echo "${PROCESS_METRICS[$metric_name]:-0}"
}

get_top_processes() {
    local type="${1:-cpu}"  # cpu, memory
    
    for key in "${!TOP_PROCESSES[@]}"; do
        if [[ "$key" =~ ^${type}_ ]]; then
            echo "${TOP_PROCESSES[$key]}"
        fi
    done
}

get_problematic_processes() {
    for key in "${!PROBLEMATIC_PROCESSES[@]}"; do
        echo "$key:${PROBLEMATIC_PROCESSES[$key]}"
    done
}

get_zombie_processes() {
    printf '%s\n' "${ZOMBIE_PROCESSES[@]}"
}

get_monitored_processes() {
    printf '%s\n' "${MONITORED_PROCESSES[@]}"
}

# === FONCTIONS D'INTERVENTION ===

cleanup_zombie_processes() {
    log_info "Tentative de nettoyage des processus zombies"
    
    find_zombie_processes
    
    if [[ ${#ZOMBIE_PROCESSES[@]} -eq 0 ]]; then
        log_info "No zombie processes to clean up"
        return 0
    fi
    
    local cleaned=0
    
    for zombie_entry in "${ZOMBIE_PROCESSES[@]}"; do
        IFS='|' read -r pid command <<< "$zombie_entry"
        
        # Récupération du processus parent
        if [[ -r "/proc/$pid/stat" ]]; then
            local stat_line
            read -r stat_line < "/proc/$pid/stat" 2>/dev/null
            local fields=($stat_line)
            local ppid="${fields[3]}"
            
            log_debug "Attempting to clean zombie $pid (parent: $ppid)"
            
            # Envoi de SIGCHLD au parent pour qu'il collecte le zombie
            if kill -CHLD "$ppid" 2>/dev/null; then
                sleep 1
                
                # Vérification si le zombie a été nettoyé
                if [[ ! -d "/proc/$pid" ]]; then
                    log_success "Zombie process $pid cleaned up"
                    ((cleaned++))
                else
                    log_warning "Zombie process $pid still present after cleanup attempt"
                fi
            else
                log_warning "Could not signal parent process $ppid of zombie $pid"
            fi
        fi
    done
    
    log_info "Zombie cleanup completed: $cleaned processes cleaned"
    return $cleaned
}

restart_critical_process() {
    local process_name="$1"
    local start_command="${2:-systemctl restart $process_name}"
    
    log_info "Attempting to restart critical process: $process_name"
    
    # Vérification si le processus est géré par systemd
    if systemctl is-enabled "$process_name" >/dev/null 2>&1; then
        if systemctl restart "$process_name"; then
            log_success "Successfully restarted service: $process_name"
            return 0
        else
            log_error "Failed to restart service: $process_name"
            return 1
        fi
    else
        # Exécution de la commande personnalisée
        log_debug "Executing custom restart command: $start_command"
        
        if eval "$start_command"; then
            log_success "Successfully executed restart command for: $process_name"
            return 0
        else
            log_error "Failed to execute restart command for: $process_name"
            return 1
        fi
    fi
}

# === INITIALISATION ===

# Chargement de la configuration si pas déjà fait
if [[ -z "${PROCESS_CPU_THRESHOLD:-}" ]]; then
    local config_dir="$(dirname "$SCRIPT_DIR")/config"
    [[ -f "$config_dir/settings.conf" ]] && source "$config_dir/settings.conf"
    [[ -f "$config_dir/thresholds.conf" ]] && source "$config_dir/thresholds.conf"
fi

log_debug "Module process_manager.sh chargé"