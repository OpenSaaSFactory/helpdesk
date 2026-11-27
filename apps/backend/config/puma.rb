max_threads = Integer(ENV.fetch("RAILS_MAX_THREADS", 5))
threads max_threads, max_threads
port ENV.fetch("PORT", 3000)

plugin :tmp_restart
