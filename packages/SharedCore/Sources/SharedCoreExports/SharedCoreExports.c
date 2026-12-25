extern void AES_encrypt(void);
extern void AES_set_encrypt_key(void);
extern void ASN1_STRING_get0_data(void);
extern void ASN1_STRING_length(void);
extern void ASN1_STRING_type(void);
extern void BIO_clear_flags(void);
extern void BIO_ctrl(void);
extern void BIO_free(void);
extern void BIO_get_data(void);
extern void BIO_meth_new(void);
extern void BIO_meth_set_create(void);
extern void BIO_meth_set_ctrl(void);
extern void BIO_meth_set_destroy(void);
extern void BIO_meth_set_puts(void);
extern void BIO_meth_set_read(void);
extern void BIO_meth_set_write(void);
extern void BIO_new(void);
extern void BIO_new_mem_buf(void);
extern void BIO_s_mem(void);
extern void BIO_set_data(void);
extern void BIO_set_flags(void);
extern void BIO_set_init(void);
extern void BIO_set_shutdown(void);
extern void BIO_vfree(void);
extern void BIO_write(void);
extern void BN_add(void);
extern void BN_add_word(void);
extern void BN_bin2bn(void);
extern void BN_bn2bin(void);
extern void BN_bn2dec(void);
extern void BN_bn2lebinpad(void);
extern void BN_check_prime(void);
extern void BN_clear_bit(void);
extern void BN_clear_free(void);
extern void BN_cmp(void);
extern void BN_copy(void);
extern void BN_CTX_free(void);
extern void BN_CTX_new(void);
extern void BN_dec2bn(void);
extern void BN_div(void);
extern void BN_div_word(void);
extern void BN_dup(void);
extern void BN_free(void);
extern void BN_gcd(void);
extern void BN_hex2bn(void);
extern void BN_is_bit_set(void);
extern void BN_lebin2bn(void);
extern void BN_mod_add(void);
extern void BN_mod_exp(void);
extern void BN_mod_inverse(void);
extern void BN_mod_mul(void);
extern void BN_mod_sub(void);
extern void BN_mod_word(void);
extern void BN_mul(void);
extern void BN_mul_word(void);
extern void BN_new(void);
extern void BN_num_bits(void);
extern void BN_pseudo_rand(void);
extern void BN_rand(void);
extern void BN_set_bit(void);
extern void BN_set_word(void);
extern void BN_sub(void);
extern void BN_sub_word(void);
extern void BN_to_ASN1_INTEGER(void);
extern void BN_zero_ex(void);
extern void CRYPTO_ctr128_encrypt(void);
extern void CRYPTO_free(void);
extern void CRYPTO_memcmp(void);
extern void d2i_X509(void);
extern void DTLS_method(void);
extern void EC_KEY_free(void);
extern void EC_KEY_generate_key(void);
extern void EC_KEY_new_by_curve_name(void);
extern void EC_KEY_set_asn1_flag(void);
extern void ERR_clear_error(void);
extern void ERR_error_string(void);
extern void ERR_error_string_n(void);
extern void ERR_get_error(void);
extern void ERR_get_error_line(void);
extern void ERR_peek_error(void);
extern void ERR_peek_last_error(void);
extern void ERR_reason_error_string(void);
extern void EVP_aes_128_ctr(void);
extern void EVP_aes_128_gcm(void);
extern void EVP_aes_192_ctr(void);
extern void EVP_aes_256_cbc(void);
extern void EVP_aes_256_ctr(void);
extern void EVP_aes_256_gcm(void);
extern void EVP_Cipher(void);
extern void EVP_CIPHER_CTX_ctrl(void);
extern void EVP_CIPHER_CTX_free(void);
extern void EVP_CIPHER_CTX_new(void);
extern void EVP_CIPHER_CTX_reset(void);
extern void EVP_CIPHER_CTX_set_padding(void);
extern void EVP_CIPHER_fetch(void);
extern void EVP_CIPHER_free(void);
extern void EVP_CipherInit_ex(void);
extern void EVP_DecryptFinal(void);
extern void EVP_DecryptInit(void);
extern void EVP_DecryptUpdate(void);
extern void EVP_Digest(void);
extern void EVP_DigestFinal_ex(void);
extern void EVP_DigestInit_ex(void);
extern void EVP_DigestSign(void);
extern void EVP_DigestSignInit(void);
extern void EVP_DigestUpdate(void);
extern void EVP_DigestVerify(void);
extern void EVP_DigestVerifyInit(void);
extern void EVP_EncryptFinal(void);
extern void EVP_EncryptFinal_ex(void);
extern void EVP_EncryptInit(void);
extern void EVP_EncryptInit_ex(void);
extern void EVP_EncryptUpdate(void);
extern void EVP_MAC_CTX_dup(void);
extern void EVP_MAC_CTX_free(void);
extern void EVP_MAC_CTX_new(void);
extern void EVP_MAC_CTX_set_params(void);
extern void EVP_MAC_fetch(void);
extern void EVP_MAC_final(void);
extern void EVP_MAC_free(void);
extern void EVP_MAC_init(void);
extern void EVP_MAC_update(void);
extern void EVP_md5(void);
extern void EVP_MD_CTX_copy_ex(void);
extern void EVP_MD_CTX_free(void);
extern void EVP_MD_CTX_new(void);
extern void EVP_MD_CTX_reset(void);
extern void EVP_MD_fetch(void);
extern void EVP_MD_free(void);
extern void EVP_MD_get_size(void);
extern void EVP_MD_get_type(void);
extern void EVP_PKEY_assign(void);
extern void EVP_PKEY_cmp(void);
extern void EVP_PKEY_CTX_free(void);
extern void EVP_PKEY_CTX_new(void);
extern void EVP_PKEY_CTX_new_id(void);
extern void EVP_PKEY_CTX_set_rsa_padding(void);
extern void EVP_PKEY_decrypt(void);
extern void EVP_PKEY_decrypt_init(void);
extern void EVP_PKEY_derive(void);
extern void EVP_PKEY_derive_init(void);
extern void EVP_PKEY_derive_set_peer(void);
extern void EVP_PKEY_encrypt(void);
extern void EVP_PKEY_encrypt_init(void);
extern void EVP_PKEY_free(void);
extern void EVP_PKEY_get_base_id(void);
extern void EVP_PKEY_get_raw_private_key(void);
extern void EVP_PKEY_get_raw_public_key(void);
extern void EVP_PKEY_keygen(void);
extern void EVP_PKEY_keygen_init(void);
extern void EVP_PKEY_missing_parameters(void);
extern void EVP_PKEY_new(void);
extern void EVP_PKEY_new_raw_private_key(void);
extern void EVP_PKEY_new_raw_public_key(void);
extern void EVP_PKEY_up_ref(void);
extern void EVP_sha1(void);
extern void EVP_sha224(void);
extern void EVP_sha256(void);
extern void EVP_sha384(void);
extern void EVP_sha512(void);
extern void HMAC(void);
extern void HMAC_CTX_free(void);
extern void HMAC_CTX_new(void);
extern void HMAC_Final(void);
extern void HMAC_Init_ex(void);
extern void HMAC_Update(void);
extern void i2d_X509(void);
extern void i2d_X509_bio(void);
extern void i2d_X509_PUBKEY(void);
extern void MD5(void);
extern void OPENSSL_cleanse(void);
extern void OPENSSL_init_crypto(void);
extern void OPENSSL_init_ssl(void);
extern void OPENSSL_sk_num(void);
extern void OPENSSL_sk_value(void);
extern void OpenSSL_version_num(void);
extern void OSSL_PARAM_construct_end(void);
extern void OSSL_PARAM_construct_utf8_string(void);
extern void PEM_read_bio_PrivateKey(void);
extern void PEM_read_bio_PUBKEY(void);
extern void PEM_read_bio_X509(void);
extern void PEM_write_bio_PrivateKey(void);
extern void PEM_write_bio_PUBKEY(void);
extern void PEM_write_bio_X509(void);
extern void PKCS5_PBKDF2_HMAC(void);
extern void RAND_add(void);
extern void RAND_bytes(void);
extern void RSA_free(void);
extern void RSA_generate_key_ex(void);
extern void RSA_new(void);
extern void SHA256(void);
extern void SHA256_Final(void);
extern void SHA256_Init(void);
extern void SHA256_Update(void);
extern void SHA512(void);
extern void SSL_accept(void);
extern void SSL_alert_desc_string_long(void);
extern void SSL_alert_type_string_long(void);
extern void SSL_CIPHER_get_id(void);
extern void SSL_CIPHER_standard_name(void);
extern void SSL_connect(void);
extern void SSL_ctrl(void);
extern void SSL_CTX_ctrl(void);
extern void SSL_CTX_free(void);
extern void SSL_CTX_get_cert_store(void);
extern void SSL_CTX_new(void);
extern void SSL_CTX_sess_set_new_cb(void);
extern void SSL_CTX_set_cert_verify_callback(void);
extern void SSL_CTX_set_cipher_list(void);
extern void SSL_CTX_set_info_callback(void);
extern void SSL_CTX_set_options(void);
extern void SSL_CTX_set_tlsext_use_srtp(void);
extern void SSL_CTX_set_verify(void);
extern void SSL_CTX_set_verify_depth(void);
extern void SSL_CTX_up_ref(void);
extern void SSL_CTX_use_certificate(void);
extern void SSL_CTX_use_PrivateKey(void);
extern void SSL_export_keying_material(void);
extern void SSL_free(void);
extern void SSL_get1_peer_certificate(void);
extern void SSL_get_current_cipher(void);
extern void SSL_get_error(void);
extern void SSL_get_ex_data(void);
extern void SSL_get_ex_data_X509_STORE_CTX_idx(void);
extern void SSL_get_selected_srtp_profile(void);
extern void SSL_get_verify_result(void);
extern void SSL_new(void);
extern void SSL_pending(void);
extern void SSL_read(void);
extern void SSL_SESSION_free(void);
extern void SSL_session_reused(void);
extern void SSL_set_alpn_protos(void);
extern void SSL_set_bio(void);
extern void SSL_set_ex_data(void);
extern void SSL_set_options(void);
extern void SSL_set_read_ahead(void);
extern void SSL_set_session(void);
extern void SSL_shutdown(void);
extern void SSL_state_string_long(void);
extern void SSL_version(void);
extern void SSL_write(void);
extern void TLS_method(void);
extern void X509_check_host(void);
extern void X509_cmp(void);
extern void X509_digest(void);
extern void X509_free(void);
extern void X509_get_serialNumber(void);
extern void X509_get_signature_nid(void);
extern void X509_get_X509_PUBKEY(void);
extern void X509_getm_notAfter(void);
extern void X509_getm_notBefore(void);
extern void X509_NAME_add_entry_by_NID(void);
extern void X509_NAME_free(void);
extern void X509_NAME_new(void);
extern void X509_new(void);
extern void X509_set_issuer_name(void);
extern void X509_set_pubkey(void);
extern void X509_set_subject_name(void);
extern void X509_set_version(void);
extern void X509_sign(void);
extern void X509_STORE_add_cert(void);
extern void X509_STORE_CTX_get0_cert(void);
extern void X509_STORE_CTX_get0_chain(void);
extern void X509_STORE_CTX_get0_untrusted(void);
extern void X509_STORE_CTX_get_current_cert(void);
extern void X509_STORE_CTX_get_ex_data(void);
extern void X509_STORE_CTX_set_error(void);
extern void X509_time_adj(void);
extern void X509_up_ref(void);

__attribute__((used)) static void (*const sharedcore_openssl[])(void) = {
    AES_encrypt,
    AES_set_encrypt_key,
    ASN1_STRING_get0_data,
    ASN1_STRING_length,
    ASN1_STRING_type,
    BIO_clear_flags,
    BIO_ctrl,
    BIO_free,
    BIO_get_data,
    BIO_meth_new,
    BIO_meth_set_create,
    BIO_meth_set_ctrl,
    BIO_meth_set_destroy,
    BIO_meth_set_puts,
    BIO_meth_set_read,
    BIO_meth_set_write,
    BIO_new,
    BIO_new_mem_buf,
    BIO_s_mem,
    BIO_set_data,
    BIO_set_flags,
    BIO_set_init,
    BIO_set_shutdown,
    BIO_vfree,
    BIO_write,
    BN_add,
    BN_add_word,
    BN_bin2bn,
    BN_bn2bin,
    BN_bn2dec,
    BN_bn2lebinpad,
    BN_check_prime,
    BN_clear_bit,
    BN_clear_free,
    BN_cmp,
    BN_copy,
    BN_CTX_free,
    BN_CTX_new,
    BN_dec2bn,
    BN_div,
    BN_div_word,
    BN_dup,
    BN_free,
    BN_gcd,
    BN_hex2bn,
    BN_is_bit_set,
    BN_lebin2bn,
    BN_mod_add,
    BN_mod_exp,
    BN_mod_inverse,
    BN_mod_mul,
    BN_mod_sub,
    BN_mod_word,
    BN_mul,
    BN_mul_word,
    BN_new,
    BN_num_bits,
    BN_pseudo_rand,
    BN_rand,
    BN_set_bit,
    BN_set_word,
    BN_sub,
    BN_sub_word,
    BN_to_ASN1_INTEGER,
    BN_zero_ex,
    CRYPTO_ctr128_encrypt,
    CRYPTO_free,
    CRYPTO_memcmp,
    d2i_X509,
    DTLS_method,
    EC_KEY_free,
    EC_KEY_generate_key,
    EC_KEY_new_by_curve_name,
    EC_KEY_set_asn1_flag,
    ERR_clear_error,
    ERR_error_string,
    ERR_error_string_n,
    ERR_get_error,
    ERR_get_error_line,
    ERR_peek_error,
    ERR_peek_last_error,
    ERR_reason_error_string,
    EVP_aes_128_ctr,
    EVP_aes_128_gcm,
    EVP_aes_192_ctr,
    EVP_aes_256_cbc,
    EVP_aes_256_ctr,
    EVP_aes_256_gcm,
    EVP_Cipher,
    EVP_CIPHER_CTX_ctrl,
    EVP_CIPHER_CTX_free,
    EVP_CIPHER_CTX_new,
    EVP_CIPHER_CTX_reset,
    EVP_CIPHER_CTX_set_padding,
    EVP_CIPHER_fetch,
    EVP_CIPHER_free,
    EVP_CipherInit_ex,
    EVP_DecryptFinal,
    EVP_DecryptInit,
    EVP_DecryptUpdate,
    EVP_Digest,
    EVP_DigestFinal_ex,
    EVP_DigestInit_ex,
    EVP_DigestSign,
    EVP_DigestSignInit,
    EVP_DigestUpdate,
    EVP_DigestVerify,
    EVP_DigestVerifyInit,
    EVP_EncryptFinal,
    EVP_EncryptFinal_ex,
    EVP_EncryptInit,
    EVP_EncryptInit_ex,
    EVP_EncryptUpdate,
    EVP_MAC_CTX_dup,
    EVP_MAC_CTX_free,
    EVP_MAC_CTX_new,
    EVP_MAC_CTX_set_params,
    EVP_MAC_fetch,
    EVP_MAC_final,
    EVP_MAC_free,
    EVP_MAC_init,
    EVP_MAC_update,
    EVP_md5,
    EVP_MD_CTX_copy_ex,
    EVP_MD_CTX_free,
    EVP_MD_CTX_new,
    EVP_MD_CTX_reset,
    EVP_MD_fetch,
    EVP_MD_free,
    EVP_MD_get_size,
    EVP_MD_get_type,
    EVP_PKEY_assign,
    EVP_PKEY_cmp,
    EVP_PKEY_CTX_free,
    EVP_PKEY_CTX_new,
    EVP_PKEY_CTX_new_id,
    EVP_PKEY_CTX_set_rsa_padding,
    EVP_PKEY_decrypt,
    EVP_PKEY_decrypt_init,
    EVP_PKEY_derive,
    EVP_PKEY_derive_init,
    EVP_PKEY_derive_set_peer,
    EVP_PKEY_encrypt,
    EVP_PKEY_encrypt_init,
    EVP_PKEY_free,
    EVP_PKEY_get_base_id,
    EVP_PKEY_get_raw_private_key,
    EVP_PKEY_get_raw_public_key,
    EVP_PKEY_keygen,
    EVP_PKEY_keygen_init,
    EVP_PKEY_missing_parameters,
    EVP_PKEY_new,
    EVP_PKEY_new_raw_private_key,
    EVP_PKEY_new_raw_public_key,
    EVP_PKEY_up_ref,
    EVP_sha1,
    EVP_sha224,
    EVP_sha256,
    EVP_sha384,
    EVP_sha512,
    HMAC,
    HMAC_CTX_free,
    HMAC_CTX_new,
    HMAC_Final,
    HMAC_Init_ex,
    HMAC_Update,
    i2d_X509,
    i2d_X509_bio,
    i2d_X509_PUBKEY,
    MD5,
    OPENSSL_cleanse,
    OPENSSL_init_crypto,
    OPENSSL_init_ssl,
    OPENSSL_sk_num,
    OPENSSL_sk_value,
    OpenSSL_version_num,
    OSSL_PARAM_construct_end,
    OSSL_PARAM_construct_utf8_string,
    PEM_read_bio_PrivateKey,
    PEM_read_bio_PUBKEY,
    PEM_read_bio_X509,
    PEM_write_bio_PrivateKey,
    PEM_write_bio_PUBKEY,
    PEM_write_bio_X509,
    PKCS5_PBKDF2_HMAC,
    RAND_add,
    RAND_bytes,
    RSA_free,
    RSA_generate_key_ex,
    RSA_new,
    SHA256,
    SHA256_Final,
    SHA256_Init,
    SHA256_Update,
    SHA512,
    SSL_accept,
    SSL_alert_desc_string_long,
    SSL_alert_type_string_long,
    SSL_CIPHER_get_id,
    SSL_CIPHER_standard_name,
    SSL_connect,
    SSL_ctrl,
    SSL_CTX_ctrl,
    SSL_CTX_free,
    SSL_CTX_get_cert_store,
    SSL_CTX_new,
    SSL_CTX_sess_set_new_cb,
    SSL_CTX_set_cert_verify_callback,
    SSL_CTX_set_cipher_list,
    SSL_CTX_set_info_callback,
    SSL_CTX_set_options,
    SSL_CTX_set_tlsext_use_srtp,
    SSL_CTX_set_verify,
    SSL_CTX_set_verify_depth,
    SSL_CTX_up_ref,
    SSL_CTX_use_certificate,
    SSL_CTX_use_PrivateKey,
    SSL_export_keying_material,
    SSL_free,
    SSL_get1_peer_certificate,
    SSL_get_current_cipher,
    SSL_get_error,
    SSL_get_ex_data,
    SSL_get_ex_data_X509_STORE_CTX_idx,
    SSL_get_selected_srtp_profile,
    SSL_get_verify_result,
    SSL_new,
    SSL_pending,
    SSL_read,
    SSL_SESSION_free,
    SSL_session_reused,
    SSL_set_alpn_protos,
    SSL_set_bio,
    SSL_set_ex_data,
    SSL_set_options,
    SSL_set_read_ahead,
    SSL_set_session,
    SSL_shutdown,
    SSL_state_string_long,
    SSL_version,
    SSL_write,
    TLS_method,
    X509_check_host,
    X509_cmp,
    X509_digest,
    X509_free,
    X509_get_serialNumber,
    X509_get_signature_nid,
    X509_get_X509_PUBKEY,
    X509_getm_notAfter,
    X509_getm_notBefore,
    X509_NAME_add_entry_by_NID,
    X509_NAME_free,
    X509_NAME_new,
    X509_new,
    X509_set_issuer_name,
    X509_set_pubkey,
    X509_set_subject_name,
    X509_set_version,
    X509_sign,
    X509_STORE_add_cert,
    X509_STORE_CTX_get0_cert,
    X509_STORE_CTX_get0_chain,
    X509_STORE_CTX_get0_untrusted,
    X509_STORE_CTX_get_current_cert,
    X509_STORE_CTX_get_ex_data,
    X509_STORE_CTX_set_error,
    X509_time_adj,
    X509_up_ref,
};

extern void jpeg_abort_decompress(void);
extern void jpeg_CreateDecompress(void);
extern void jpeg_destroy_decompress(void);
extern void jpeg_read_header(void);
extern void jpeg_read_raw_data(void);
extern void jpeg_resync_to_restart(void);
extern void jpeg_start_decompress(void);
extern void jpeg_std_error(void);

__attribute__((used)) static void (*const sharedcore_jpeg[])(void) = {
    jpeg_abort_decompress,
    jpeg_CreateDecompress,
    jpeg_destroy_decompress,
    jpeg_read_header,
    jpeg_read_raw_data,
    jpeg_resync_to_restart,
    jpeg_start_decompress,
    jpeg_std_error,
};
