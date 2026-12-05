# Derive installation-specific keys independently of Rails' cookie signing keys.
Rails.application.config.before_initialize do
  generator = Rails.application.key_generator
  encryption = Rails.application.config.active_record.encryption
  encryption.primary_key = generator.generate_key("studytrack/ar-encryption/primary/v1", 32).unpack1("H*")
  encryption.key_derivation_salt = generator.generate_key("studytrack/ar-encryption/salt/v1", 32).unpack1("H*")
end
