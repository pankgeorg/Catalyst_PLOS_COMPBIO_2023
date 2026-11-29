using JSON
using Test

ENV["GKSwstype"] = "100"
using Plots
driver = isempty(ARGS) ?
    joinpath(dirname(@__DIR__), "Plots", "roadrunner_comparison.jl") : abspath(only(ARGS))

function write_timings(dir, edit; include_bcr)
    files = Dict{String, Any}()
    for (panel, (model, ode_method, ssa_method, species)) in enumerate(
            (
                ("multistate", "Vern6", "RSSA", 9),
                ("multisite2", "BS5", "RSSA", 66),
                ("egfr_net", "VCABM", "RSSACR", 356),
            )
        )
        for (names, ode) in (
                (("roadrunner_ss_sim_ODE_$model", "catalyst_ss_sim_$(ode_method)_NoLinSolver_$model"), true),
                (("roadrunner_SSA_$model", "catalyst_Direct_$model", "catalyst_$(ssa_method)_$model"), false),
            )
            for (source, name) in enumerate(names)
                configuration = Dict{String, Any}("time_points" => 2, "state_count" => species)
                if ode
                    configuration["abstol"] = 1.0e-9
                    configuration["reltol"] = 1.0e-6
                end
                index = 3 * (panel - 1) + source
                horizons = ode ? [1.0, 2.0] : [10.0, 20.0 + index]
                medians = ode ? [0.5, 0.75] : [index + 0.5, index + 0.75]
                if ode && model == "egfr_net"
                    medians[1] = source == 1 ? 1200.0 : 6.523982
                end
                files["$name.json"] = Dict(
                    "medians" => medians, "lengs" => horizons, "configuration" => configuration
                )
            end
        end
    end
    if include_bcr
        for file in ("roadrunner_ss_sim_ODE_BCR.json", "catalyst_CVODE_BDF_sparse_pc_GMRES_BCR.json")
            files[file] = Dict("medians" => [1.0])
        end
    end
    edit(files)
    for (file, data) in files
        open(io -> JSON.print(io, data), joinpath(dir, file), "w")
    end
    return
end

function run_comparison(edit = identity; include_bcr = false)
    return mktempdir() do root
        write_timings(mkpath(joinpath(root, "Benchmarking_results", "Threads_1")), edit; include_bcr)
        plot_dir = mkpath(joinpath(root, "Plots"))
        figures = mkpath(joinpath(plot_dir, "Benchmark_results"))
        plot_script = Module(gensym(:Comparison))
        message = cd(plot_dir) do
            try
                Base.include(plot_script, driver)
                nothing
            catch err
                sprint(showerror, err)
            end
        end
        return (; message, files = readdir(figures), plot_script)
    end
end

@testset "RoadRunner comparison timing contract" begin
    @testset "matching inputs without BCR" begin
        result = run_comparison()
        @show result.message result.files
        @test isnothing(result.message)
        @test result.files == ["roadrunner_comparison_ode.png", "roadrunner_comparison_ssa.png"]
        @testset "SSA series use their source data and solver names" begin
            for (panel, other_solver) in enumerate(("RSSA", "RSSA", "RSSACR"))
                series = result.plot_script.plot_ssa[panel].series_list
                @test length(series) == 3
                labels = (
                    "Catalyst ($other_solver, via JumpProcesses)", "RoadRunner (Direct)",
                    "Catalyst (Direct, via JumpProcesses)",
                )
                for (curve, source, label) in zip(series, (3, 1, 2), labels)
                    index = 3 * (panel - 1) + source
                    @test curve[:x] == [10.0, 20.0 + index]
                    @test curve[:y] == [index + 0.5, index + 0.75]
                    @test curve[:label] == label
                end
            end
        end
        @testset "EGFR ODE shows both medians on a positive log axis" begin
            panel = result.plot_script.plot_ode[3]
            low, high = ylims(panel)
            @show low high
            @test panel[:yaxis][:scale] == :log10
            @test 0 < low < 6.523982 < 1200.0 < high
            bars = filter(series -> series[:seriestype] == :shape, panel.series_list)
            @test length(bars) == 2
            for (bar, median) in zip(bars, (6.523982, 1200.0))
                coordinates = filter(isfinite, bar[:y])
                @test median in coordinates
                @test low <= minimum(coordinates) < median
            end
        end
    end

    rr = "roadrunner_ss_sim_ODE_multistate.json"
    catalyst = "catalyst_ss_sim_Vern6_NoLinSolver_multistate.json"
    for file in (rr, catalyst)
        @testset "legacy input $file" begin
            result = run_comparison(files -> delete!(files[file], "configuration"); include_bcr = true)
            @test result.message isa String && occursin("$file is missing configuration metadata", result.message)
            @test isempty(result.files)
        end
    end
    for (field, value) in (
            "abstol" => 1.0e-8, "reltol" => 1.0e-5, "time_points" => 3, "state_count" => 8,
        )
        @testset "incompatible $field" begin
            result = run_comparison(files -> files[catalyst]["configuration"][field] = value; include_bcr = true)
            @test result.message isa String && occursin("Incompatible configuration.$field", result.message)
            @test isempty(result.files)
        end
    end
    @testset "incomplete ODE configuration" begin
        result = run_comparison(files -> delete!(files[rr]["configuration"], "abstol"); include_bcr = true)
        @test result.message isa String && occursin("invalid configuration.abstol", result.message)
        @test isempty(result.files)
    end
    @testset "different ODE horizons" begin
        result = run_comparison(files -> files[catalyst]["lengs"] = [1.0, 3.0]; include_bcr = true)
        @test result.message isa String && occursin("Mismatched ODE horizons", result.message)
        @test isempty(result.files)
    end
    @testset "ODE tolerances in SSA metadata" begin
        result = run_comparison(files -> files["roadrunner_SSA_multistate.json"]["configuration"]["abstol"] = 1.0e-9; include_bcr = true)
        @test result.message isa String && occursin("ODE tolerances in an SSA configuration", result.message)
        @test isempty(result.files)
    end
    @testset "incompatible SSA variant" begin
        result = run_comparison(files -> files["catalyst_RSSA_multisite2.json"]["configuration"]["state_count"] = 65; include_bcr = true)
        @test result.message isa String &&
            occursin("Incompatible configuration.state_count", result.message) &&
            occursin("catalyst_RSSA_multisite2.json", result.message)
        @test isempty(result.files)
    end
end
