class BusinessHours
  InvalidSchedule = Class.new(StandardError)
  DAYS = %w[sun mon tue wed thu fri sat].freeze
  CLOCK_TIME = /\A(?:[01][0-9]|2[0-3]):[0-5][0-9]\z/

  def self.validate!(enabled:, timezone:, schedule:)
    unless [true, false].include?(enabled) && schedule.is_a?(Hash) && (schedule.keys - DAYS).empty?
      raise InvalidSchedule, "Provide enabled and a schedule keyed by sun through sat."
    end
    unless (timezone.nil? && !enabled) || (timezone.is_a?(String) && timezone.bytesize <= 100 && TZInfo::Timezone.get(timezone))
      raise InvalidSchedule, "Provide an IANA time zone before enabling operating hours."
    end

    DAYS.to_h do |day|
      intervals = schedule.fetch(day, [])
      unless intervals.is_a?(Array) && intervals.length <= 24
        raise InvalidSchedule, "Provide up to 24 opening intervals for each day."
      end
      intervals = intervals.map do |interval|
        unless interval.is_a?(Hash) && interval.keys.sort == %w[end start]
          raise InvalidSchedule, "Each interval must have a start and end in HH:MM format."
        end
        start, finish = interval.values_at("start", "end")
        unless start.is_a?(String) && finish.is_a?(String) && CLOCK_TIME.match?(start) &&
            (CLOCK_TIME.match?(finish) || finish == "24:00") && start < finish
          raise InvalidSchedule, "An opening interval must end after it starts on the same day."
        end
        { "start" => start, "end" => finish }
      end.sort_by { |range| range.fetch("start") }
      if intervals.each_cons(2).any? { |first, second| first.fetch("end") > second.fetch("start") }
        raise InvalidSchedule, "Opening intervals on the same day must not overlap."
      end

      [day, intervals]
    end
  rescue TZInfo::InvalidTimezoneIdentifier
    raise InvalidSchedule, "Provide a valid IANA time zone."
  end

  def initialize(inbox)
    @enabled = inbox.business_hours_enabled?
    @schedule = inbox.business_hours_schedule
    @timezone = TZInfo::Timezone.get(inbox.business_hours_timezone) if @enabled
  end

  def open_at?(instant)
    return true unless @enabled

    local = @timezone.to_local(instant.utc)
    clock = local.strftime("%H:%M")
    intervals(local.to_date).any? { |interval| interval.fetch("start") <= clock && clock < interval.fetch("end") }
  end

  def status_at(instant)
    return unless @enabled

    open = open_at?(instant)
    { open: open, timezone: @timezone.identifier, next_open_at: open ? nil : next_open_at(instant)&.iso8601(6) }
  end

  private

  def intervals(date)
    @schedule.fetch(DAYS.fetch(date.wday), [])
  end

  def next_open_at(instant)
    date = @timezone.to_local(instant.utc).to_date
    candidates = (date..date + 8).flat_map do |day|
      intervals(day).flat_map do |interval|
        hour, minute = interval.fetch("start").split(":").map(&:to_i)
        local = Time.utc(day.year, day.month, day.day, hour, minute)
        @timezone.periods_for_local(local).map { |period| local - period.observed_utc_offset }
      end
    end
    candidates.concat(@timezone.transitions_up_to(10.days.since(instant).utc, instant.utc).map { |transition| transition.at.to_time.utc })
    candidates.select { |candidate| candidate > instant && open_at?(candidate) }.min
  end
end
