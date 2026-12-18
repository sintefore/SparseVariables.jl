"""
    make_filter_fun(c, pos)

Return function to use for filtering depending on the type and value of `c`
to apply at position `pos`
"""
make_filter_fun(c, pos) = x -> x[pos] == c
make_filter_fun(c::Base.Fix2, pos) = x -> c(x[pos])
make_filter_fun(c::Function, pos) = x -> c(x[pos])
make_filter_fun(c::Colon, pos) = x -> true
make_filter_fun(c) = x -> x == c
make_filter_fun(c::Base.Fix2) = x -> c(x)
make_filter_fun(c::Function) = x -> c(x)
make_filter_fun(c::Colon) = x -> true
make_filter_fun(c::AbstractRange, pos) = x -> x[pos] in c
make_filter_fun(c::AbstractRange) = x -> x in c

"""
	recursive_filter(fs, data)
Filter `data` recursively with functions `fs`
"""
function recursive_filter(fs, data)
    (f, rest) = Iterators.peel(fs)
    if isempty(rest)
        return filter(f, data)
    else
        return recursive_filter(rest, filter(f, data))
    end
end

"""
    indices_fun(some_tuple)

Return functions to be used for filtering from a tuple following the format
supported by `make_filter_fun`
"""
function indices_fun(some_tuple)
    return (make_filter_fun(v, pos) for (pos, v) in enumerate(some_tuple))
end

"""
    _select_rowwise(a, pattern)

Filter iterable data a by tuple `pattern` by row (slow)
"""
function _select_rowwise(a, pattern)
    return filter(x -> reduce(&, f(x) for f in indices_fun(pattern)), a)
end

"""
    _select_colwise(a, pattern)

Filter iterable data a by tuple `pattern` by column (recursively)
"""
function _select_colwise(a, pattern)
    return recursive_filter(indices_fun(pattern), a)
end

"""
    _select_gen(a, pattern)

Filter iterable data `a` by tuple `pattern` by row, using generated function for speed.
See more straight-forward implementations `_select_rowwise` and `_select_colwise` for reference.
"""
function _select_gen(a, pattern)
    return _filter(x -> _select_generated(pattern, x), a)
end

# `filter`, but for `Indices` without Dictionaries' `insert!`, whose error
# message prints the key (not trim-safe for every key type). The elements are
# unique already; same result.
_filter(pred::F, a) where {F} = filter(pred, a)
function _filter(pred::F, a::Indices{I}) where {F,I}
    return Indices{I}(I[x for x in a if pred(x)])
end

# As `collect(T, _select_gen(a, pattern))`, without the intermediate `Indices`
# (its insertion error message prints the key, which `--trim` cannot compile for
# every key type).
function _select_keys(::Type{T}, a, pattern) where {T}
    return T[x for x in a if _select_generated(pattern, x)]
end

"""
    _select_gen_perm(a, pattern, perm)
Filter iterable `data` byt tuple `pattern` by row using generated function that permutes the sequence of
evaluation by the permutation tuple `perm` for improved control as this can give performance advantages,
depending on the uniqueness of the search pattern and cost of function evaluation.

## Example

```
a = vcat(repeat([("volvo", 1988, "red"), ], 99), ("bmw", 1989, "green"))
pat = (contains("w"), 1989, "green")
_select_gen_perm(a, pat, (1,2,3)) # like _select_gen(a, pat), slower
_select_gen_perm(a, pat, (3,2,1)) # faster
```

"""
function _select_gen_perm(a, pattern, perm)
    return _filter(x -> _select_gen_permute(pattern, x, perm), a)
end

"""
    _select_generated(pat,x,::Val{N}) where N

Compose function from pattern `pat` to filter entire tuple at once, see `_select_rowwise` for reference.
"""
_select_generated(pat, x) = _select_generated(pat, x, Val(length(pat)))

@generated function _select_generated(pat, x, ::Val{N}) where {N}
    ex = :(true)
    for i in 1:N
        ex = :($ex && make_filter_fun(pat[$i])(x[$i]))
    end
    return :($ex)
end

function _select_gen_permute(pat, x, permutation)
    return _select_gen_permute(pat, x, permutation, Val(length(pat)))
end

"""
    Permutation{N,K}
Encode permutation as number of elements to permute `N` and number in sequence of permutations `K`
to use for dispatch.
"""
struct Permutation{N,K} end
Permutation(t::Tuple) = Permutation{length(t),_encode_permutation(t)}()

"""
    _encode_permutation(permutation)

Return integer encoding the `permutation` (as base N)
"""
# encode_permutation(permutation) = sum((permutation .- 1) .* _base_factors(Val(length(permutation))))
@generated function _encode_permutation(permutation::NTuple{N,M}) where {N,M}
    s = :(0)
    if will_overflow(N)
        N = big(N)
    end
    for i in 1:N
        bf = N^(N - i)
        s = :($s + (permutation[$i] - 1) * $bf)
    end
    return s
end

"""
    _decode_permutation(N, K)
Return decoded permutation from `N` (base) and `K` (number)
"""

function _decode_permutation(N, K)
    perm = Int[]
    base_factors = _base_factors(Val(N))
    tmp = K
    for i in 1:N
        p = div(tmp, base_factors[i])
        tmp -= p * base_factors[i]
        push!(perm, p + 1)
    end
    return tuple(perm...)
end

will_overflow(N) = sum(big(n)^N for n in 1:N) > typemax(Int)

@generated function _base_factors(::Val{N}) where {N}
    base_factors = []
    if will_overflow(N)
        N = big(N)
    end
    for i in N:-1:1
        push!(base_factors, N^(i - 1))
    end
    ex = :($base_factors)
    return ex
end

@generated function _select_gen_permute(pat, x, ::Permutation{N,K}) where {N,K}
    ex = :(true)
    fs = []
    for i in 1:N
        push!(fs, :(make_filter_fun(pat[$i])(x[$i])))
    end
    perm = _decode_permutation(N, K)
    for i in 1:N
        p_i = perm[i]
        ex = :($ex && $(fs[p_i]))
    end
    return :($ex)
end

# The same with the permutation as a value (a tuple of positions): unrolled over
# the steps and the positions, so that no type is made from the run-time values
# of `perm` (as `Permutation(perm)` does, which `--trim` cannot compile).
@generated function _select_gen_permute(
    pat,
    x,
    perm::NTuple{N,Integer},
) where {N}
    ex = :(true)
    for s in 1:N
        step = :(throw(ArgumentError("not a permutation")))
        for p in N:-1:1
            step = :(perm[$s] == $p ? make_filter_fun(pat[$p])(x[$p]) : $step)
        end
        ex = :($ex && $step)
    end
    return ex
end

"""
    select(dict, indices)
Return subset of `dict` matching selection defined by indices
"""
select(dict, indices) = _select_gen(dict, indices)
function select(dict, indices, permutation)
    return _select_gen_perm(dict, indices, permutation)
end
function select(dict, sh_pat::NamedTuple, names)
    pat, perm = expand_shorthand(sh_pat, names)
    return select(dict, pat, perm)
end
function select(dict::Dictionary, indices)
    # As `getindices(dict, inds)` (which is this `map`), without its subset check
    # and `getindex`, whose error messages print the keys (not trim-safe): the
    # selected keys are keys of `dict`.
    inds = select(keys(dict), indices)
    return map(i -> gettokenvalue(dict, last(gettoken(dict, i))), inds)
end
select(dict, f::Function) = filter(f, dict)

function select_test(dict, indices, cache)
    return cache ? _select_cached(dict, indices) :
           _select_gen(keys(dict), indices)
end

function _select_cached(sa, pat) end

# The positions of `patnames` in `names`, then the other positions in order. The
# tuple lengths come from the types (the names of a NamedTuple are in its type).
function permfromnames(
    names::NamedTuple{NN},
    patnames::NTuple{K,Symbol},
) where {NN,K}
    N = length(NN)
    perm = ntuple(i -> Int(names[patnames[i]]), Val(K))
    rest = ntuple(j -> _nth_missing(perm, N, j), Val(N - K))
    return (perm..., rest...)
end
function permfromnames(names::NamedTuple, patnames)
    return permfromnames(names, Tuple(patnames))
end

# The `j`-th of `1:n` that is not in `perm`.
function _nth_missing(perm, n, j)
    for p in 1:n
        p in perm && continue
        j -= 1
        j == 0 && return p
    end
    return throw(ArgumentError("not a permutation"))
end

_select_all(x) = true

# The pattern for all `names` (`_select_all` for the ones not in `sh_pat`), and
# the permutation. Generated from the names in the types.
@generated function expand_shorthand(
    sh_pat::NamedTuple{SN},
    names::NamedTuple{NN},
) where {SN,NN}
    elems = [
        n in SN ? :(getfield(sh_pat, $(QuoteNode(n)))) : :_select_all for
        n in NN
    ]
    pat = Expr(:tuple, elems...)
    return :(($pat, permfromnames(names, $SN)))
end

"""
    isfixed(t)
Return false for functions, wildcards and ranges, true for all other types
Works on types because it is used in generated function
"""
isfixed(t) = true
isfixed(::Type{T} where {T<:Function}) = false
isfixed(::Type{T} where {T<:AbstractRange}) = false

@generated function _getindex(
    sa::AbstractSparseArray{T,N},
    tpl::Tuple,
) where {T,N}
    lookup = true
    for t in fieldtypes(tpl)
        if !isfixed(t)
            lookup = false
        end
    end

    if lookup
        return :(get(_data(sa), tpl, zero(T)))
    else
        return :(_make_slice(sa, tpl))
    end
end

_select_var(sa, tpl) = getindices(_data(sa), select_test(sa, tpl, true))
